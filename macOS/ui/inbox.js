'use strict';

// Review filters the Inbox locally. Sync writes only to a dedicated decisions folder.
const foldedDomains=new Set();
const isReviewView=()=>box==='Review'||box==='Declined';
const isAccepted=m=>domainGate.status(state,m)==='allowed';
const activeInbox=m=>m.box==='Inbox'&&isAccepted(m)&&!sleepy(m);
const isFolded=k=>isReviewView()?foldedDomains.has(k):collapsed.has(k);
let lastDomainChange=null,domainSaving=false,settingsPanel=null;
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
 if(!$('overlay').hidden&&$('theme-choice')){
  settingsPanel=$('overlay').firstElementChild;
  settingsPanel.remove();
 }
 senderReview.manage();
}
function closeDialog(){
 if(settingsPanel&&$('overlay').querySelector('.sr-manage-head')){
  $('overlay').replaceChildren(settingsPanel);settingsPanel=null;
 }else{
  settingsPanel=null;$('overlay').hidden=true;
 }
}
let domainSyncing=false,domainAgain=false,domainSyncError=false,lastDomainCheck=0,domainEpoch=0;
function resetDomainSession(){
 domainEpoch++;lastDomainCheck=0;domainAgain=false;domainSyncError=false;lastDomainChange=null;
}
function refreshDomainManager(){
 if($('overlay').hidden||!$('overlay').querySelector('.sr-manage-head'))return;
 const input=document.querySelector('[data-sender-filter]'),value=input.value,focused=input===document.activeElement;
 const top=document.querySelector('.sr-domain-list').scrollTop;
 senderReview.manage();
 const field=document.querySelector('[data-sender-filter]');
 field.value=value;field.dispatchEvent(new Event('input'));if(focused)field.focus();
 document.querySelector('.sr-domain-list').scrollTop=top;
}
async function syncDomains(){
 if(!connected||offline||!state.user||signInPaused())return;
 if(domainSaving||domainSyncing){domainAgain=true;return}
 const account=state.user,epoch=domainEpoch,review=domainGate.initialize(state);
 const currentSession=()=>epoch===domainEpoch&&connected&&state.user===account&&state.domainReview===review;
 domainSyncing=true;domainAgain=false;lastDomainCheck=Date.now();
 try{
  const result=await api('domainSync',{account,records:domainGate.records(state)});
  if(!currentSession())return;
  if(domainSaving){domainAgain=true;return}
  if(!Array.isArray(result?.records))throw Error('Sender decisions are unavailable.');
  domainSyncError=false;
  // Merge into live state so that a newer edit made while waiting cannot
  // be overwritten by an older reply or by an offline device reconnecting.
  const waiting=zen.reviewBatch();
  if(domainGate.merge(state,result.records)){
   zen.releaseApproved(waiting);
   if(lastDomainChange&&review.records[lastDomainChange.host]?.id!==lastDomainChange.id)lastDomainChange=null;
   updateGoal();render();await save();
  }
 }catch(e){
  // A failure in the private folder must never take the regular Inbox offline.
  if(currentSession())domainSyncError=true;
 }finally{
  domainSyncing=false;
  if(currentSession())refreshDomainManager();
  if(domainAgain&&!domainSaving)syncDomains();
 }
}
function resumeMailbox(force=false){
 if(!connected||!loaded||syncing||busy||activeSend||signInPaused())return;
 if(!force&&Date.now()-lastDomainCheck<30000)return;
 sync('Inbox','resume',true);
}
async function applyDomain(host,decision,manage=false,undo=false){
 if(domainSaving)return;
 const review=domainGate.initialize(state);
 const prior=review.decisions[host],record=review.records[host];
 const previous=prior||(Object.hasOwn(review.known,host)?'allowed':'pending');
 const waiting=decision==='allowed'?zen.reviewBatch():[];
 if((previous===decision&&record)||!domainGate.decide(state,host,decision))return;
 const released=zen.releaseApproved(waiting);
 domainSaving=true;
 const oldGoal=state.zeroArt;
 try{
  updateGoal();await save();
 }catch(e){
  if(prior)review.decisions[host]=prior;else delete review.decisions[host];
  if(record)review.records[host]=record;else delete review.records[host];
  if(waiting.length)Object.assign(zen.work().deferred,released);
  state.zeroArt=oldGoal;render();throw e;
 }finally{domainSaving=false}
 lastDomainChange=undo?null:{host,previous,id:review.records[host].id};
 selection.clear();foldedDomains.delete(host);
 render();
 if(manage)refreshDomainManager();
 toast(host+(decision==='allowed'?' allowed.':decision==='declined'?' declined.':' returned to Review.'),undo?null:'undoDomain','Undo');
 syncDomains();
}
function undoDomain(){
 if(lastDomainChange)return applyDomain(lastDomainChange.host,lastDomainChange.previous,true,true);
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
 if(query())return empty('search','No matches','Try another search.');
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
