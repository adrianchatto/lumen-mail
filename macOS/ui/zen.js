'use strict';
// The order is the on-wire settings schema, shared with ZenOptions on iPhone.
const zen = (() => {
 const features={focus:'One message at a time',today:'Today’s three priorities',wait:'Follow up on sent mail',remember:'Don’t let me forget',desk:'Back at my desk',timer:'Five-minute sessions',quiet:'Quiet delivery',drafts:'Unfinished drafts',art:'Progress illustrations',counts:'Hide inbox counts',smart:'Next steps and smart snooze'};
 const names=Object.keys(features);
 const defaults=()=>({enabled:false,days:3,minutes:30,revision:0,...Object.fromEntries(names.map(k=>[k,true]))});
 const config=()=>({...defaults(),...state.zen});
 const on=k=>!!state.zen?.enabled&&state.zen[k]!==false;
 const work=()=>state.zenWork??={tasks:[],waiting:[],deferred:{},snoozes:{},vip:[]};
 const uid=m=>m.box==='Inbox'&&m.valid&&m.uid?'i'+m.valid+'-'+m.uid:'local-'+key(m);
 const serialize=c=>['1',c.revision,['enabled',...names].map(k=>c[k]?1:0).join(''),c.days,c.minutes].join('-');
 function receive(str) {
  if(!/^1-[0-9]{13}-[01]{12}-(1|2|3|5|7)-(15|30|60)$/.test(str))return;
  const [,stamp,bits,days,minutes]=str.split('-');
  if(+stamp<=config().revision||+stamp>Date.now()+86400000||state.zenPending)return;
  const c={days:+days,minutes:+minutes,revision:+stamp};
  ['enabled',...names].forEach((k,i)=>c[k]=bits[i]==='1');
  state.zen=c;stop(false);
 }
 let writing=false;
 async function upload(){
  if(!state.zenPending||!connected||offline||writing)return;
  const value=serialize(config());writing=true;
  try{
   const result=await api('zenPreferences',{value});
   if(result?.preferences===value&&serialize(config())===value){delete state.zenPending;await save()}
  }catch{toast('Zen settings saved here. Sync will retry when you refresh.')}
  finally{writing=false}
 }
 function set(c){
  if(serialize(c)===serialize(config()))return;
  state.zen={...c,revision:Math.max(Date.now(),config().revision+1)};
  state.zenPending=true;
  if(!on('quiet'))work().deferred={};
  stop(false);
 }
 function settingsPanel(){
  const c=config();
  const options=(values,v)=>values.map(n=>'<option '+(n===v?'selected':'')+'>'+n+'</option>').join('');
  return '<fieldset class="zenSettings"><legend>Mail experience</legend><div class="zenModes">'+
   ['Classic','Zen Mode'].map((s,i)=>'<label><input type="radio" name="experience" id="experience'+i+'" '+(+c.enabled===i?'checked':'')+'>'+s+'</label>').join('')+'</div>'+
   '<p>Zen Mode offers ADHD-friendly tools for focusing and following up. Switches sync through a Buddha Mail Settings folder in iCloud Mail. Your lists stay on this device.</p>'+
   '<details><summary>Customise Zen Mode</summary>'+names.map(k=>'<label class="setting"><span>'+features[k]+'</span><input id="zen-'+k+'" type="checkbox" '+(c[k]?'checked':'')+'></label>').join('')+
   '<label class="setting">Follow up after (days)<select id="zenDays">'+options([1,2,3,5,7],c.days)+'</select></label>'+
   '<label class="setting">Quiet batches (minutes)<select id="zenMinutes">'+options([15,30,60],c.minutes)+'</select></label>'+
   '<p>New inbox mail waits for the next batch while the app is open. Refresh to see it now. Pinned mail and VIPs come through at the next check.</p>'+
   '<label>VIP addresses on this device<input id="zenVIP" placeholder="Separate with commas" value="'+esc(work().vip.join(', '))+'"></label></details></fieldset>';
 }
 function apply(){
  const c=config();c.enabled=$('experience1').checked;
  for(const k of names)c[k]=$('zen-'+k).checked;
  c.days=+$('zenDays').value;c.minutes=+$('zenMinutes').value;
  work().vip=$('zenVIP').value.toLowerCase().split(/[\s,;]+/).filter(Boolean).slice(0,100);
  set(c);
 }
 let session=null,lastDay='',lastDue=0,deskNotice='';
 const available=()=>state.rows.filter(m=>activeInbox(m)&&mailVisible(m)&&!held(m)).sort((a,b)=>b.date-a.date);
 // Keep the batch deadline, but only offer release for mail that could
 // otherwise appear in the inbox. Review and snooze still take precedence.
 const held=m=>on('quiet')&&activeInbox(m)&&mailVisible(m)&&!m.desk&&!isPin(m)&&!work().vip.includes(m.fromAddr?.toLowerCase())&&work().deferred[uid(m)]>Date.now();
 // Snapshot before a decision changes. Replaying an existing approval must
 // not release later messages from the same sender or change another batch.
 function reviewBatch(){
  const deadlines=state.zenWork?.deferred;
  if(!deadlines)return [];
  return state.rows.filter(m=>m.box==='Inbox'&&deadlines[uid(m)]&&!isAccepted(m));
 }
 function releaseApproved(previous){
  const released={};
  for(const m of previous)if(isAccepted(m)){
   const id=uid(m);
   released[id]=work().deferred[id];
   delete work().deferred[id];
  }
  return released;
 }
 const task=m=>work().tasks.find(t=>t.id===uid(m));
 const title=m=>m.subject||m.name||'(No subject)';
 function add(m,priority=false,note=''){
  let t=task(m);
  if(!t){t={id:uid(m),mid:m.mid,subject:title(m),created:Date.now()};work().tasks.push(t)}
  if(note)t.note=note.slice(0,200);
  if(priority)t.priority=Date.now();
  return t;
 }
 function today(){
  const rows=available(),byID=new Map(rows.map(m=>[uid(m),m]));
  const entries=work().tasks.filter(t=>!state.rows.some(m=>uid(m)===t.id&&(sleepy(m)||held(m)||!isAccepted(m)))).map(t=>({...t,m:byID.get(t.id)}));
  entries.sort((a,b)=>(b.priority||0)-(a.priority||0)||a.created-b.created);
  const extras=rows.filter(m=>!task(m)&&!work().dismissed?.[uid(m)]).sort((a,b)=>score(b)-score(a));
  function score(m){return (m.desk?8:0)+(isPin(m)?4:0)+(category(m)==='People'?2:0)+(!m.read?1:0)}
  return entries.concat(extras.map(m=>({id:uid(m),subject:title(m),m}))).slice(0,3);
 }
 function ingest(page,quiet){
  receive(page.zenPreferences);
  if(page.zenError)toast('Couldn’t check Zen settings. Your local choices are unchanged.');
  const w=work(),now=Date.now();
  const seen=new Set(state.rows.filter(m=>m.box==='Inbox').map(uid));
  const span=config().minutes*60000;
  if(!quiet||!on('quiet'))w.deferred={};
  for(const m of page.rows){
   if(quiet&&on('quiet')&&liveMailReady&&!seen.has(uid(m))&&!m.desk&&!isPin(m)&&!w.vip.includes(m.fromAddr?.toLowerCase()))w.deferred[uid(m)]=(Math.floor(now/span)+1)*span;
  }
  const replies=new Set(page.rows.flatMap(m=>m.replyIDs||[]));
  w.waiting=w.waiting.filter(t=>!replies.has(t.id));
  for(const id in w.deferred)if(w.deferred[id]<=now)delete w.deferred[id];
  if(state.zenPending)upload();
 }
 function sent(d,res){
  if(on('wait')&&res.sentID&&d.followUpRequested===true){
   work().waiting.push({id:res.sentID,subject:d.subject||'(No subject)',due:Date.now()+config().days*86400000});
  }
  if(session&&d.mid&&current()?.mid===d.mid)queueMicrotask(advance);
  if(d.followUpRequested===true&&(!on('wait')||!res.sentID))return 'Buddha Mail couldn’t add the follow-up.';
 }
 function renderFollowUpOption(requested=false){
  const days=config().days;
  $('zenCompose').innerHTML=on('wait')?'<label><input id="zenTrack" type="checkbox" aria-describedby="zen-follow-up-details"'+
   (requested?' checked':'')+'> Follow up in '+days+' '+(days===1?'day':'days')+'</label>'+
   '<p id="zen-follow-up-details">Adds this message to My day on this device. Buddha Mail checks for replies in your inbox and shows due alerts in the app while it’s open, visible and online.</p>':'';
 }
 function snoozed(m,wake){
  if(wake>Date.now()){
   if(on('smart'))work().snoozes[uid(m)]=(work().snoozes[uid(m)]||0)+1;
   if(session)advance();
  }
 }
 function navHTML(){
  if(!state.zen?.enabled)return '';
  const due=work().waiting.filter(t=>t.due<=Date.now()).length;
  const desk=available().filter(m=>m.desk).length;
  let label='My day';
  if(on('desk')&&desk)label+=' · '+desk+' at desk';
  else if(on('wait')&&due)label+=' · '+due+' due';
  else if(on('remember')&&work().tasks.length)label+=' · '+work().tasks.length+' to do';
  return action('zenHome',label,'nav zenNav','clock');
 }
 function listBlock(label,items,op,{remove,removeLabel='Done',canRemove=()=>true}={}){
  if(!items.length)return '';
  return '<h3>'+label+'</h3>'+items.map((item,i)=>'<div class="zenItem"><button data-do="'+op+'" data-index="'+i+'" '+(item.disabled?'disabled':'')+'><strong>'+esc(item.note||item.subject||'New message')+'</strong><small>'+esc(item.caption||'')+'</small></button>'+
   (remove&&canRemove(item)?'<button data-do="'+remove+'" data-index="'+i+'" aria-label="'+esc(removeLabel+' · '+(item.subject||'message'))+'">'+removeLabel+'</button>':'')+'</div>').join('');
 }
 let lists={};
 function home(summary=''){
  $('toast').hidden=true;
  const w=work(),rows=available(),due=w.waiting.filter(t=>t.due<=Date.now()).length;
  lists={zenToday:today(),zenTask:w.tasks.slice(),zenDraft:state.drafts.slice(),zenWait:w.waiting.slice().sort((a,b)=>a.due-b.due),zenDesk:rows.filter(m=>m.desk)};
  let content='<div class="flex"><strong class="settingsTitle">'+(summary?'A moment to pause':'My day')+'</strong><div class="space"></div>'+button('close','x','Close')+'</div>';
  if(on('art')&&(summary||!rows.length&&!w.tasks.length&&!w.waiting.length&&!state.drafts.length)){
   content+='<img class="zenArt" src="'+(summary?'bonsai':'tea')+'.png" alt="">';
  }
  if(summary)content+='<p role="status">'+esc(summary)+'</p>';
  if(on('focus')||on('timer'))content+='<div class="flex zenLaunch">'+(on('focus')?action('zenFocus','One at a time','stroke','leaf'):'')+(on('timer')?action('zenStart','Five-minute clear','primary','clock'):'')+'</div>';
  if(on('desk'))content+=listBlock('Back at my desk',lists.zenDesk,'zenDesk');
  if(on('today'))content+=listBlock('Today · up to three',lists.zenToday.map(t=>({...t,caption:t.priority?'Chosen by you':t.created?'To do':'Suggested'})),
   'zenToday',{remove:'zenDismissSuggestion',removeLabel:'Dismiss suggestion',canRemove:t=>!t.created});
  if(on('remember'))content+=listBlock('Don’t let me forget',lists.zenTask.map(t=>({...t,caption:t.note?t.subject:'Until you mark it done'})),'zenTask',{remove:'zenComplete'});
  if(on('drafts'))content+=listBlock('Pick up a draft',lists.zenDraft,'zenDraft');
  if(on('wait'))content+=listBlock('Waiting for replies'+(due?' · '+due+' due':''),lists.zenWait.map(t=>({...t,caption:(t.due<=Date.now()?'Follow up · ':'Check on ')+when(t.due,true)})),'zenWait',{remove:'zenDismiss',removeLabel:'Remove follow-up'});
  if(on('quiet')&&state.rows.some(held))content+=action('zenRelease','Show the next batch now','more');
  if(!rows.length&&!w.tasks.length&&!w.waiting.length&&!state.drafts.length)content+='<p>No new decisions right now.</p>';
  content+='<div class="flex zenLinks">'+action('zenFiles','Pinned files','stroke','folder')+action('zenSnoozed','Snoozed','stroke','clock')+'</div>';
  modal(content+action('settings','Customise Zen Mode','more'));
  $('overlay').firstElementChild.classList.add('zenDay');
 }
 function stop(paint=true){
  session=null;document.body.classList.remove('zenFocus');$('zenBar').hidden=true;
  if(paint&&loaded)render();
 }
 function advance(){
  if(!session)return;
  session.index++;next();
 }
 function next(){
  if(!session)return;
  const s=session,allowed=new Set(available().map(uid));
  while(s.index<s.ids.length&&!allowed.has(s.ids[s.index]))s.index++;
  if(s.index>=s.ids.length){stop();home('You reached the end of this batch. Take a breath.');return}
  const m=available().find(m=>uid(m)===s.ids[s.index]);
  selected=key(m);render();
 }
 function start(timed){
  closeDialog(true);stop(false);showMail();selection.clear();collapsed.clear();
  if(editing)finish();
  box='Inbox';filter='All';$('search').value='';resetSearch();
  const rows=available();
  if(!rows.length){render();toast('There’s nothing in this batch.');return}
  const ids=[...new Set([...today().filter(t=>t.m&&on('today')).map(t=>t.id),...rows.map(uid)])];
  session={ids,index:0,end:timed?Date.now()+300000:0,focus:on('focus')};
  next();
 }
 function bar(){
  const s=session;
  $('zenToggle').setAttribute('aria-pressed',String(!!state.zen?.enabled));
  $('zenToggle').title=state.zen?.enabled?'Turn off Zen Mode':'Turn on Zen Mode';
  $('zenToggle').setAttribute('aria-label',$('zenToggle').title);
  document.body.classList.toggle('zenCounts',on('counts'));
  document.body.classList.toggle('zenFocus',!!s?.focus&&!editing);
  $('zenBar').hidden=!s||!!editing;
  if(!s)return;
  const remaining=s.end?Math.max(0,Math.ceil((s.end-Date.now())/1000)):0;
  const time=s.end?(remaining?Math.floor(remaining/60)+':'+String(remaining%60).padStart(2,'0'):'Time for a break'):'';
  $('zenBar').innerHTML='<strong>'+Math.min(s.index+1,s.ids.length)+' of '+s.ids.length+'</strong><span>'+time+'</span><div class="space"></div>'+action('zenSkip','Skip','stroke')+action('zenStop','End session','stroke');
 }
 function controls(m){
  if(!state.zen?.enabled||!activeInbox(m))return '';
  const t=task(m),repeat=work().snoozes[uid(m)]>=2;
  return '<div class="zenTools">'+(on('today')?action('zenPriority',t?.priority?'Remove priority':'Today','stroke','pin'):'')+
   (on('remember')?action('zenRemember',t?'Mark done':'To do','stroke','tasks'):'')+
   (on('desk')&&m.desk?action('zenClearDesk','Clear hand-off','stroke','check'):'')+
   (on('smart')?action('zenHint',repeat?'Try a smaller step':'Find next step','stroke','spark'):'')+
   (session?action('zenDone','Done & archive','primary','archive')+action('snooze','Later','stroke','clock'):'')+'</div>'+
   (t?.note?'<p class="zenNote">'+esc(t.note)+'</p>':'');
 }
 async function hint(m){
  const body=(m.body||'').split(/\n(?:>|On .+wrote:|--\s*$)/m)[0].slice(0,4000);
  let suggestion=body.split(/[\n.!?]+/).find(s=>/\b(please|could you|can you|would you|by (?:mon|tue|wed|thu|fri)|deadline|due)\b/i.test(s))?.trim().slice(0,180)||'';
  const show=label=>modal('<div class="flex"><strong class="settingsTitle">One small next step</strong><div class="space"></div>'+button('close','x','Close')+'</div><p>'+label+'</p><input id="zenStep" maxlength="200" aria-label="Next step" placeholder="For example, check the date" value="'+esc(suggestion)+'"><div class="flex">'+action('zenSaveStep','Save to My day','primary')+action('close','Cancel','stroke')+'</div>');
  show(suggestion?'A line from the message. Edit it before saving.':'Write the smallest thing you can do next.');
  const field=$('zenStep');field.dataset.forMessage=uid(m);
  if(window.lumenClient||!body)return;
  try{
   const answer=await api('zenHint',{text:body});
   if(answer&&field===$('zenStep')&&!$('overlay').hidden&&field.value===suggestion&&current()===m){
    suggestion=answer;field.value=answer;field.previousElementSibling.textContent='On-device AI suggestion. Check the original before saving.';
   }
  }catch{}
 }
 async function run(op,el,m){
  if(op==='zenToggle'){
   const enabled=config().enabled;
   modal('<h3>'+(enabled?'Turn off Zen Mode?':'Turn on Zen Mode?')+'</h3><p>'+
    (enabled?'This ends any focus session and returns mail to the Classic view. Your My day lists stay saved on this device.':
     'My day offers optional focus sessions, priorities and follow-ups. Quiet delivery can hold new inbox mail until the next batch. Change this in Settings.')+
    '</p>'+action(enabled?'zenDisable':'zenEnable',enabled?'Turn off Zen Mode':'Turn on Zen Mode','primary')+action('close','Cancel','stroke'));
   return;
  }
  if(op==='zenEnable'||op==='zenDisable'){
   if($('overlay').hidden||!$('overlay').contains(el))return;
   const enabled=op==='zenEnable',previous=state.zen,pending=state.zenPending;
   const previousSession=session,deferred=work().deferred;
   set({...config(),enabled});
   try{await save()}catch(error){
    state.zen=previous;state.zenPending=pending;work().deferred=deferred;session=previousSession;
    render();throw error;
   }
   if(editing)renderFollowUpOption($('zenTrack')?.checked===true);
   closeDialog();render();upload();
   if(enabled&&!editing)home();
   return;
  }
  if(op==='zenHome'){home();return}
  if(op==='zenFiles'){closeDialog();stop(false);return fileShelf.handle('Files')}
  if(op==='zenSnoozed'){closeDialog();navigate('Snoozed');return}
  if(op==='zenStart'||op==='zenFocus'){if(on(op==='zenStart'?'timer':'focus'))start(op==='zenStart');return}
  if(op==='zenStop'){const count=session?.index||0;stop();home(count?'You worked through '+count+' messages. Take a breath.':'Pick up again whenever you like.');return}
  if(op==='zenSkip'){advance();return}
  if(op==='zenPrev'){session.index=Math.max(0,session.index-1);next();return}
  if(op==='zenRelease'){work().deferred={};closeDialog();render();await save();return}
  const i=Number(el?.dataset.index),w=work();
  if(op==='zenDismissSuggestion'){
   const suggestion=lists.zenToday?.[i];
   if(!suggestion||suggestion.created)return;
   (w.dismissed??={})[suggestion.id]=true;
   home();await save();return;
  }
  if(op==='zenComplete'||op==='zenDismiss'){
   const waiting=op==='zenDismiss',list=waiting?'waiting':'tasks',t=lists[waiting?'zenWait':'zenTask'][i];
   if(!t)return;
   w[list]=w[list].filter(x=>x.id!==t.id);await save();render();home();return;
  }
  if(lists[op]){
   const t=lists[op][i];if(!t)return;
   closeDialog();stop(false);
   if(op==='zenDraft'){compose('edit',t);return}
   const found=state.rows.find(x=>op==='zenWait'?x.mid===t.id:op==='zenDesk'?key(x)===key(t):uid(x)===t.id||(t.mid&&t.mid===x.mid));
   if(found&&op==='zenDesk'){navigate('Inbox');collapsed.clear();select(key(found),true);return}
   if(found){openLinkedMail(found.mid||found.id);return}
   navigate(op==='zenWait'?'Sent':'Inbox');$('search').value=t.subject;render();toast('Search for this conversation in saved mail or iCloud.');return
  }
  if(!m||!activeInbox(m))return;
  const t=task(m);
  if(op==='zenHint'){await hint(m);return}
  if(op==='zenSaveStep'){if($('zenStep')?.dataset.forMessage!==uid(m)){toast('The selected message changed. Reopen its next step.');return}const value=$('zenStep')?.value.trim();if(!value)return;add(m,true,value);closeDialog()}
  else if(op==='zenPriority'){if(t?.priority)delete t.priority;else add(m,true)}
  else if(op==='zenRemember'){if(t)w.tasks=w.tasks.filter(x=>x!==t);else add(m)}
  else if(op==='zenDone'){await performMail([m],'archive','Archive',true);return}
  else if(op==='zenClearDesk'){
   const res=await api('batch',{op:'desk',items:[{...refs(m),on:false}]});
   if(!res?.results?.[0]?.ok)throw Error('Could not clear the hand-off. Refresh and try again.');
   m.desk=false;for(const row of state.rows)if(uid(row)===uid(m))row.desk=false;
  }
  await save();if(session&&op!=='zenClearDesk')advance();else render();
 }
 function moved(rows,target,completeTask){
  if(!state.zenWork&&!session)return;
  for(const m of rows){
   if(target==='Archive'&&completeTask)work().tasks=work().tasks.filter(t=>t.id!==uid(m));
   delete work().snoozes[uid(m)];delete work().deferred[uid(m)];
   if(work().dismissed)delete work().dismissed[uid(m)];
  }
 }
 function paint(){
  bar();
  if(session&&!editing&&(!current()||uid(current())!==session.ids[session.index])){queueMicrotask(()=>{if(session&&!editing)next()});return}
  if(!state.zen?.enabled||editing||!$('overlay').hidden||session)return;
  const desk=on('desk')&&available().filter(m=>m.desk);
  if(desk?.length&&deskNotice!==desk.map(uid).join()){
   deskNotice=desk.map(uid).join();toast('Ready at your desk · '+desk.length,'zenHome','Open');
  }
 }
 setInterval(()=>{
  if(!loaded||!state.zen?.enabled)return;
  const now=Date.now(),w=work();
  if(session&&!editing){
   if(session.end&&now>=session.end&&$('overlay').hidden){stop();home('Five minutes complete. Continue whenever you like.');return}
   const remaining=Math.max(0,Math.ceil((session.end-now)/1000));
   const label=$('zenBar').querySelector('span');if(label&&session.end)label.textContent=Math.floor(remaining/60)+':'+String(remaining%60).padStart(2,'0');
  }
  if(Object.values(w.deferred).some(d=>d<=now)){
   for(const id in w.deferred)if(w.deferred[id]<=now)delete w.deferred[id];
   render(false);
  }
  const due=on('wait')?w.waiting.filter(t=>t.due<=now).length:0;
  const day=new Date().toDateString();
  const ready=connected&&liveMailReady&&!offline;
  if(!editing&&!session&&!document.hidden&&$('overlay').hidden&&((ready&&due!==lastDue)||day!==lastDay)){
   if(ready||!due)lastDue=due;
   lastDay=day;sidebar();
   if(on('desk')&&available().some(m=>m.desk))return;
   if(due&&ready)toast(due+' follow-up'+(due===1?'':'s')+' to review','zenHome','My day');
   else if(on('remember')&&w.tasks.length)toast('Your saved next steps are ready.','zenHome','My day');
   else if(on('drafts')&&state.drafts.length)toast('Pick up an unfinished draft.','zenHome','My day');
  }
 },1000);
 return {on,settingsPanel,apply,upload,receive,ingest,held,reviewBatch,releaseApproved,navHTML,paint,controls,run,stop,sent,compose:renderFollowUpOption,snoozed,moved,bar,active:()=>!!session,serialize,config,work,today};
})();
paths.leaf='M20 4c-7 0-13 3-13 10a4 4 0 0 0 4 4c7 0 10-6 9-14ZM4 20l9-9';
$('zenToggle').innerHTML=icon('leaf',20);
