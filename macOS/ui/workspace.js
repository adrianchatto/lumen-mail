'use strict';
const standardFolders=['Inbox','Sent','Drafts','Archive','Junk','Trash'];
function mailFolders(){
 return [...new Set([...standardFolders,...(state.boxes||[])])].filter(v=>typeof v==='string'&&v.length&&v.toLowerCase()!=='buddha mail decisions');
}
function setSpace(name){
 $('mailSpace').hidden=name==='Mail';
 $('folderToggle').hidden=name!=='Mail';
 document.body.classList.toggle('organizing',name!=='Mail');
}
function showMail(){
 window.organizer?.hide();setSpace('Mail');
 scheduleArchiveSearch(searchSession());
}
async function showOrganizer(kind,message){
 if(editing&&!await closeSavedDraft())return;
 toggleSidebar(false);
 selection.clear();setSpace(kind);
 organizer.show(kind,message?{...message,from:message.fromAddr}:null);
 focusOrganizer();
}
function focusOrganizer(){
 const title=$('organizer').querySelector('h1');
 if(title){title.tabIndex=-1;title.focus()}
}
function openLinkedMail(id,focusReader=compactPane.matches){
 const m=[...state.rows,...searchRows()].find(m=>m.mid===id||m.id===id);
 if(!m){toast('This message isn’t saved on this Mac. Search iCloud Mail to find it.');return}
 showMail();
 if(shown.some(row=>key(row)===key(m))){select(key(m),true,focusReader);return}
 collapsed.clear();
 const status=domainGate.status(state,m);
 navigate(status==='pending'?'Review':status==='declined'?'Declined':standardFolders.includes(m.box)?m.box:'folder:'+m.box);
 if(!shown.some(n=>key(n)===key(m))){$('search').value=m.subject||m.fromAddr||'Message';searchSession().linked=m;render()}
 select(key(m),true,focusReader);
}
function mailMenu(el,m){
 if(!m)return;
 if(m.box==='Local'){menu(el,action('deleteDraft','Discard draft','danger','trash'),'Draft actions');return}
 const folders=mailFolders().filter(k=>k!==m.box);
 const snooze=m.box==='Inbox'||sleepy(m)?action('snooze',sleepy(m)?'Return to Inbox':'Snooze…','','clock'):'';
 menu(el,action('replyAll','Reply all','','all')+action('forward','Forward','','forward')+
 action('read',m.read?'Mark unread':'Mark read','',m.read?'mail':'open')+action('pin',isPin(m)?'Unpin':'Pin','','pin')+snooze+
 (m.box==='Trash'?'':action('trash','Move to Trash','danger','trash'))+
 (m.box==='Inbox'?action('category','Change Smart group…','','list'):'')+
 senderReview.actions(m)+action('createTask',window.lumenClient?'Create reminder…':'Create Apple Reminder…','','tasks')+
 (window.lumenClient?'':action('createNote','Save to Apple Notes…','','draft'))+
 '<small>Move to</small>'+folders.map(k=>'<button data-do="moveTo" data-to="'+esc(k)+'">'+icon(nav[k]||'folder',16)+'<span class="cut">'+esc(k)+'</span></button>').join(''),'Message actions');
}
function selectAllMail(){
 const focus=document.activeElement;
 if(!loaded||editing||!$('overlay').hidden||!$('organizer').hidden||focus?.matches('input,textarea,select,[contenteditable=true]'))return false;
 if(focus?.closest('#reader')&&getSelection()?.toString())return false;
 selection.selectAll();return true;
}
function senders(){return [state.user,...(state.aliases||[])].filter(Boolean)}
function chooseSender(d={},m){
 const addresses=senders(),to=m?.box==='Sent'?[m.fromAddr]:[...(m?.to||[]),...(m?.cc||[])];
 const match=addr=>addresses.find(a=>a.toLowerCase()===addr?.toLowerCase());
 const chosen=match(d.fromAddress)||to.map(match).find(Boolean)||match(state.defaultFrom)||addresses[0];
 $('from').innerHTML=addresses.map(v=>'<option>'+esc(v)+'</option>').join('')||'<option value="">iCloud Mail</option>';
 if(chosen)$('from').value=chosen;
 if(d.fromAddress&&!match(d.fromAddress))toast('The saved sender is unavailable. Review From before sending.');
}
function senderSettings(){
 const options=senders().map(v=>'<option '+(v===state.defaultFrom?'selected':'')+'>'+esc(v)+'</option>').join('');
 return '<h3>Sending addresses</h3><p class="hint">Add aliases or custom domain addresses set up with your iCloud Mail account. Separate addresses with commas.</p>'+
 '<input id="aliases" aria-label="Additional sending addresses" spellcheck="false" autocomplete="off" placeholder="name@example.com" value="'+esc((state.aliases||[]).join(', '))+'">'+
 '<label class="setting"><strong>Default From</strong><select id="defaultFrom">'+(options||'<option value="">iCloud Mail</option>')+'</select></label>';
}
function aliasValues(){
 const seen=new Set([(state.user||'').toLowerCase()]);
 return $('aliases').value.split(/[,;\s]+/).filter(v=>{
  if(!v||seen.has(v.toLowerCase()))return false;
  seen.add(v.toLowerCase());return true
 });
}
document.addEventListener('input',e=>{
 if(e.target.id!=='aliases')return;
 let prior=$('defaultFrom').value;
 $('defaultFrom').replaceChildren(...[state.user,...aliasValues()].filter(Boolean).map(v=>new Option(v,v,false,v===prior)));
});
function saveSenders(){
 if(!$('aliases'))return;
 const extra=aliasValues();
 if(extra.length>20||extra.some(v=>v.length>254||!/^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}$/.test(v))){
  $('aliases').focus();throw Error('Enter up to 20 valid email addresses.')
 }
 state.aliases=extra;state.defaultFrom=$('defaultFrom').value||state.user||'';
}

