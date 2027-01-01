'use strict';

// Review filters the Inbox locally. Sync writes only to a dedicated decisions folder.
const foldedDomains=new Set();
const isReviewView=()=>box==='Review'||box==='Declined';
const isAccepted=m=>domainGate.status(state,m)==='allowed';
const activeInbox=m=>m.box==='Inbox'&&isAccepted(m)&&!sleepy(m);
const isFolded=k=>isReviewView()?foldedDomains.has(k):collapsed.has(k);
let lastDomainChange=null,domainSaving=false;
function domainGroups(rows){
 const groups=new Map();
 for(const m of rows){
  const d=domainGate.domain(m);
  if(!groups.has(d))groups.set(d,[]);
  groups.get(d).push(m);
 }
 return groups;
}
function domainHeader(domain,rows){
 return '<button class="group domain-group '+(isFolded(domain)?'closed':'')+'" data-do="toggleDomain" data-domain="'+esc(domain)+'" aria-expanded="'+!isFolded(domain)+'">'+
  icon('mail',15)+'<span class="cut" title="'+esc(domain)+'">'+esc(domain)+'</span><small>'+rows.length+'</small><span class="space"></span>'+icon('down',14)+'</button>';
}
function toggleDomain(d){
 if(foldedDomains.has(d))foldedDomains.delete(d);else foldedDomains.add(d);
 render(false);
}
function reviewTabs(){
 return action('nav-Review','Review',box==='Review'?'selected':'','review')+
  action('nav-Declined','Declined',box==='Declined'?'selected':'','declined');
}
function openDomainManager(){
 senderReview.manage();
}
const domainPollDelay=15000;
const domainRetryDelays=[2000,5000,15000,30000,60000];
const domainFailureCodes=new Set(['auth','network','server','open','read','write','verify','throttled']);
const terminalDomainFailure=code=>code==='auth'||code==='throttled';
let domainSyncing=false,domainAgain=false,domainSyncError='',domainFailures=0,domainBlocked=false;
let domainNeedsSave=false,senderInboxRefresh=false;
let domainTimer=null,lastDomainCheck=0,lastMailboxCheck=0,domainEpoch=0;

function stopDomainTimer(){
 if(domainTimer!==null)clearTimeout(domainTimer);
 domainTimer=null;
}
function resetDomainSession(){
 stopDomainTimer();
 domainEpoch++;lastDomainCheck=0;lastMailboxCheck=0;domainAgain=false;domainSyncError='';
 domainFailures=0;domainBlocked=false;domainNeedsSave=false;senderInboxRefresh=false;lastDomainChange=null;
}
function scheduleDomainCheck(){
 if(!connected||!state.user||document.hidden||domainBlocked||signInPaused())return;
 const delay=domainFailures?domainRetryDelays[Math.min(domainFailures-1,domainRetryDelays.length-1)]:domainPollDelay;
 domainTimer=setTimeout(()=>{
  domainTimer=null;
  if(!document.hidden)syncDomains();
 },delay);
}
function resumeSenderSync(online=false){
 if(document.hidden||(!online&&domainTimer!==null&&(Date.now()-lastDomainCheck<1000||domainFailures)))return;
 syncDomains();
}
function domainFailure(result){
 const code=result?.senderSyncFailure;
 if(domainFailureCodes.has(code))return code;
 switch(result?.connectionFailure){
 case 'auth-rejected': case 'password-expired': return 'auth';
 case 'imap-throttled': return 'throttled';
 case 'imap-connect-failed': case 'imap-session-lost': return 'network';
 default: return Array.isArray(result?.records)?'':'server';
 }
}
function refreshDomainManager(){
 if($('overlay').hidden||!$('overlay').querySelector('.sr-manage-head'))return;
 const input=document.querySelector('[data-sender-filter]'),value=input.value,focus=rememberFocus($('overlay'));
 const top=document.querySelector('.sr-domain-list').scrollTop;
 senderReview.manage();
 const field=document.querySelector('[data-sender-filter]');
 field.value=value;field.dispatchEvent(new Event('input'));
 if(focus)restoreFocus(focus,field);
 document.querySelector('.sr-domain-list').scrollTop=top;
}
async function syncDomains(immediate=false){
 if(!loaded||!connected||!state.user||signInPaused()||(domainBlocked&&!immediate))return;
 if(domainSaving||domainSyncing){
  if(immediate||domainSaving)domainAgain=true;
  return;
 }
 stopDomainTimer();
 const account=state.user,epoch=domainEpoch,review=domainGate.initialize(state);
 const currentSession=()=>epoch===domainEpoch&&connected&&state.user===account&&state.domainReview===review;
 const previousError=domainSyncError;
 let changed=false;
 domainSyncing=true;domainAgain=false;lastDomainCheck=Date.now();
 try{
  const result=await api('domainSync',{account,records:domainGate.records(state)});
  if(!currentSession())return;
  if(domainSaving){domainAgain=true;return}
  const code=domainFailure(result);
  if(code)throw Object.assign(new Error(),{senderSyncFailure:code});
  // Merge into live state so a newer edit cannot be overwritten by an older reply.
  const waiting=zen.reviewBatch();
  changed=domainGate.merge(state,result.records);
  if(changed){
   mailReader.policyChanged();
   zen.releaseApproved(waiting);
   if(lastDomainChange&&review.records[lastDomainChange.host]?.id!==lastDomainChange.id)lastDomainChange=null;
   updateGoal();domainNeedsSave=true;
  }
  if(domainNeedsSave)await save();
  if(currentSession()){
   domainNeedsSave=false;
   domainFailures=0;domainBlocked=false;domainSyncError='';
  }
 }catch(error){
  if(currentSession()){
   const code=domainFailureCodes.has(error?.senderSyncFailure)?error.senderSyncFailure:'network';
   domainFailures++;
   domainBlocked=terminalDomainFailure(code);
   // Background polling is quiet. Keep failures discoverable in the domain
   // manager; only a rejected credential or a failed user-requested sync needs
   // an immediate warning.
   if(code==='auth'||immediate)domainSyncError=code;
   else if(!terminalDomainFailure(code))domainSyncError='';
  }
 }finally{
  domainSyncing=false;
  if(currentSession()&&(changed||previousError!==domainSyncError)){
   render(changed);
   refreshDomainManager();
   if(changed)refreshAfterSenderChange();
  }
  if(domainAgain&&!domainSaving&&!domainBlocked)syncDomains();
  else if(currentSession())scheduleDomainCheck();
 }
}
function refreshAfterSenderChange(){
 if(box!=='Inbox')return;
 senderInboxRefresh=true;
 if(syncing||busy)queuedBox='Inbox';
 else sync('Inbox','resume',true);
}
function retrySenderSync(){
 if(!connected||signInPaused()||domainSyncError==='auth'){account();return}
 return syncDomains(true);
}
function resumeMailbox(force=false){
 if(!connected||!loaded||syncing||busy||activeSend||signInPaused())return;
 if(!force&&Date.now()-lastMailboxCheck<30000)return;
 sync('Inbox','resume',true);
}
async function applyDomain(host,decision,manage=false,undo=null){
 if(domainSaving)return;
 const review=domainGate.initialize(state),epoch=domainEpoch;
 const prior=review.decisions[host],record=review.records[host];
 const familiar=domainGate.familiar(state,host),restored=review.restoredFamiliar[host];
 const previous=prior||'pending';
 const waiting=(decision==='allowed'||undo?.familiar)?zen.reviewBatch():[];
 if((previous===decision&&record&&!familiar&&!undo?.familiar)||!domainGate.decide(state,host,decision,{restoreFamiliar:undo?.familiar}))return;
 domainSaving=true;
 const oldGoal=state.zeroArt;
 let released={};
 try{
  if(decision!=='allowed')mailReader.policyChanged();
  released=zen.releaseApproved(waiting);
  updateGoal();await save();
 }catch(e){
  if(prior)review.decisions[host]=prior;else delete review.decisions[host];
  if(record)review.records[host]=record;else delete review.records[host];
  if(restored)review.restoredFamiliar[host]=restored;else delete review.restoredFamiliar[host];
  if(waiting.length)Object.assign(zen.work().deferred,released);
  if(epoch===domainEpoch){state.zeroArt=oldGoal;render()}
  if(domainAgain)queueMicrotask(()=>syncDomains());
  throw e;
 }finally{domainSaving=false}
 if(epoch!==domainEpoch){if(domainAgain)syncDomains();return}
 lastDomainChange=undo?null:{host,previous,familiar,id:review.records[host].id};
 selection.clear();foldedDomains.delete(host);
 render();
 if(manage)refreshDomainManager();
 const summary=undo?.familiar?' restored to your Inbox.':decision==='allowed'?' allowed.':decision==='declined'?' declined.':' returned to Review.';
 toast(host+summary,undo?null:'undoDomain','Undo');
 if(!domainBlocked)syncDomains(true);
}
function undoDomain(id=lastDomainChange?.id){
 const change=lastDomainChange;
 if(change&&change.id===id&&state.domainReview.records[change.host]?.id===id){
  return applyDomain(change.host,change.previous,true,change);
 }
}

// Require a complete, current Inbox result. Never infer zero from the number of
// visible rows, which also depends on filters, collapsed groups and pending moves.
let inboxTotal=null;
const artwork=[
 ['stillness.png','A smiling Buddha meditating by a lotus pond as an envelope floats into the morning sky.'],
 ['tea.png','A smiling Buddha enjoying a cup of tea under a pine tree, with a sealed letter nearby.']
];
function confirmedClear(){
 if(!connected||offline||busy||inboxTotal===null||state.pages.Inbox?.more)return false;
 const inbox=state.rows.filter(m=>m.box==='Inbox');
 return inbox.length===inboxTotal&&!inbox.some(activeInbox);
}
function updateGoal(){
 // The previous version had three landscapes. Treat a missing or obsolete
 // index as a fresh choice, including when the old Inbox was already clear.
 const saved=state.zeroArt;
 const prior=Number.isInteger(saved?.index)&&saved.index>=0&&saved.index<artwork.length?saved:null;
 if(state.rows.some(activeInbox)){
  if(prior?.clear)state.zeroArt={index:prior.index,clear:false};
  return
 }
 if(!confirmedClear()||prior?.clear)return;
 const options=artwork.map((_,i)=>i).filter(i=>i!==prior?.index);
 state.zeroArt={index:options[Math.floor(Math.random()*options.length)],clear:true};
}
function inboxGoal(){
 return box==='Inbox'&&!query()&&filter==='All'&&confirmedClear();
}
function goalArtwork(){
 updateGoal();
 const [image,alt]=artwork[state.zeroArt.index];
 const count=domainGroups(state.rows.filter(m=>domainGate.status(state,m)==='pending')).size;
 const waiting=count?action('nav-Review',count+(count===1?' new domain to review':' new domains to review'),'zero-review','review'):'';
 return '<section class="inbox-zero" aria-label="Inbox Zero"><div class="zero-content">'+
  '<img class="zero-art" src="'+image+'" alt="'+alt+'" width="1536" height="1024">'+
  '<h2>Inbox zero. <em>Inner peace.</em></h2><p>You’re all caught up.</p>'+waiting+'</div></section>';
}
function emptyList(zero){
 if(filter!=='All')return empty('filter','No messages','Try clearing your filter.');
 if(box==='Review')return empty('check','Nothing to review','Mail from new domains will appear here.');
 if(box==='Declined')return empty('declined','No declined mail','You can change a domain decision under Manage.');
 if(zero)return '<div class="zero-list">'+icon('check',16)+'Inbox clear</div>';
 if(box==='Inbox'&&state.rows.some(zen.held))return empty('clock','Quiet delivery')+action('zenRelease','Show new mail now','more');
 if(box==='Inbox'&&busy)return empty('clock','Finishing changes…');
 if(box==='Inbox'&&connected&&state.pages.Inbox?.more)return empty('inbox','More mail available','Load older messages to continue.');
 if(box==='Inbox'&&connected&&inboxTotal===null)return empty('refresh',offline?'Refresh needed':'Checking your inbox…');
 return empty(nav[box]||'folder','No messages',!connected?'Connect to iCloud to load more mail.':'Nothing here yet.');
}
