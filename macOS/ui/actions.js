'use strict';
// Keep the original rows until iCloud confirms each UID. Pending moves are
// hidden from every view and never committed to the cache on optimism alone.
const pendingRows=new Map(),outbox=[];
let changeEpoch=0,draining=null;
function mailVisible(m){return pendingRows.get(key(m))?.op!=='move'}
const undoableMove=()=>outbox.filter(job=>job.op==='move'&&!job.ready).at(-1);
function paintQueue(){
 const last=undoableMove();
 $('undoBar').hidden=!last;
 if(last)$('undoBar').querySelector('span').textContent=(last.rows.length===1?'Message':last.rows.length+' messages')+' moved to '+last.target;
 if(busy!==Boolean(pendingRows.size)){
  busy=Boolean(pendingRows.size);
  api('pending',{active:busy}).catch(fail);
 }
}
function releaseJob(job){
 clearTimeout(job.timer);
 job.rows.forEach(m=>{if(pendingRows.get(key(m))===job)pendingRows.delete(key(m))});
 paintQueue();
}
function undoMove(){
 const job=undoableMove();
 if(!job)return;
 outbox.splice(outbox.indexOf(job),1);releaseJob(job);
 if(outbox[0]?.ready)drain();
 if(job.box===box&&job.selected)selected=job.selected;
 render();resumeSync()
}
function resumeSync(){
 if(!busy&&queuedBox&&!syncing){
  let target=queuedBox;queuedBox=null;
  if(target===realBox())sync(target,'',true);
 }
}
async function commitMail(job){
 const {rows,op,target,on,markRead}=job;
 let errors=[],success=new Set();
 try{
  const res=await api('batch',{op,items:rows.map(refs),target,on,markRead});
  for(const [i,m] of rows.entries()){
   const item=res?.results?.[i];
   if(item?.ok)success.add(key(m));
   else errors.push(item?.error||'iCloud could not confirm a change.');
  }
 }catch(e){errors=rows.map(()=>e.message||String(e))}
 if(op==='move'){
  zen.moved(rows.filter(m=>success.has(key(m))),target,job.completeTask);
  for(const row of rows)if(success.has(key(row)))delete state.pins[pinKey(row)];
  for(const id of success){delete state.snooze[id];delete state.pins[id]}
  state.rows=state.rows.filter(m=>!success.has(key(m)));
  removeSearchRows(success);
  if(success.size&&(target==='Inbox'||rows.some(m=>m.box==='Inbox'&&success.has(key(m))))){
   inboxTotal=null;
   if(realBox()==='Inbox'&&!state.rows.some(activeInbox))queuedBox='Inbox';
  }
  if(realBox()===target&&success.size)queuedBox=target;
 }else{
  for(const m of [...state.rows,...searchRows()])if(pendingRows.get(key(m))===job)
   m.read=success.has(key(m))?on:job.previous.get(key(m));
 }
 if(errors.length){
  offline=true;
  toast(errors.length+' of '+rows.length+' unchanged here. '+errors[0]+' Refresh to check iCloud.');
 }else offline=false;
 changeEpoch++;
 if(success.size)await save().catch(()=>{});
 releaseJob(job);
 if(op==='move'&&!success.size&&job.selected&&job.box===box)selected=job.selected;
 render();resumeSync();
}
function drain(){
 if(!draining)draining=(async()=>{
  while(outbox[0]?.ready){
   const next=outbox.shift();paintQueue();
   try{await commitMail(next)}
   catch(e){releaseJob(next);render();fail(e)}
  }
 })().finally(()=>{draining=null;if(outbox[0]?.ready)drain()});
 return draining;
}
async function flushMoves(){
 for(const job of outbox){clearTimeout(job.timer);job.ready=true}
 paintQueue();
 do{await drain()}while(outbox[0]?.ready)
}
// Serialize toggles so a slow acknowledgement cannot undo the most recent click.
let pinWrites=Promise.resolve();
const latestPinWrite=new Map();
function queuePin(row,on){
 const id=pinKey(row),account=state.user,token={};
 latestPinWrite.set(id,token);
 pinWrites=pinWrites.then(async()=>{
  if(account!==state.user||latestPinWrite.get(id)!==token)return;
  try{
   const reply=await api('star',{...refs(row),on});
   if(!reply?.ok)throw Error('Unconfirmed pin');
   if(account!==state.user||latestPinWrite.get(id)!==token)return;
   changeEpoch++;
   for(const m of [...state.rows,...searchRows()])if(pinKey(m)===id)m.flagged=on;
   // Keep the local choice until a subsequent page also observes the write.
   (state.pinReceipts??={})[id]={on,at:Date.now()};
   await save();
  }catch(error){
   if(account===state.user&&latestPinWrite.get(id)===token)
    toast('Pin change kept on this device. iCloud did not confirm it.');
  }finally{if(latestPinWrite.get(id)===token)latestPinWrite.delete(id)}
 });
 return pinWrites;
}
async function performMail(messages,actionName,target,completeTask=false){
 const unique=new Map(messages.filter(m=>m&&m.box!=='Local'&&mailVisible(m)).map(m=>[key(m),m]));
 let rows=[...unique.values()];
 if(!rows.length){toast('Select a message in a mailbox.');return}
 if(actionName==='pin'){
  const on=rows.some(m=>!isPin(m));
  for(const m of rows){
   migratePin(m);
   if(state.pinReceipts)delete state.pinReceipts[pinKey(m)];
   state.pins[pinKey(m)]=on;
   if(on&&!state.rows.some(row=>pinKey(row)===pinKey(m)))state.rows.push({...m});
  }
  changeEpoch++;
  render();
  const local=save();
  const writes=rows.filter(m=>connected&&m.uid&&m.valid).map(m=>queuePin(m,on));
  await Promise.all([local,...writes]);return
 }
 if(!connected){account('Connect to change these messages on iCloud.');return}
 if(rows.some(m=>!m.uid||!m.valid)){toast('Refresh this mailbox to load current messages.');await sync(rows.find(m=>!m.uid||!m.valid).box);return}
 const op=['read','unread'].includes(actionName)?'read':'move';
 const on=actionName==='read';
 if(op==='move'){
  target=({archive:'Archive',trash:'Trash',restore:'Inbox'})[actionName]||target;
  if(!mailFolders().includes(target)){toast('Choose an available iCloud folder.');return}
  rows=rows.filter(m=>m.box!==target);
  if(!rows.length){toast('Already in '+target+'.');return}
 }
 const job={rows,box,selected,op,completeTask,on,target:target||'',markRead:target==='Archive'&&state.markReadOnArchive!==false,ready:op==='read'};
 if(op==='read'){
  job.previous=new Map(rows.map(m=>[key(m),m.read]));
  for(const m of [...state.rows,...searchRows()])if(job.previous.has(key(m)))m.read=on;
 }
 rows.forEach(m=>pendingRows.set(key(m),job));
 changeEpoch++;
 outbox.push(job);paintQueue();
 if(op==='move'){
  if(pendingRows.has(selected)){
   const index=shown.indexOf(current());
   const next=shown.slice(index+1).find(mailVisible)||shown.slice(0,index).reverse().find(mailVisible);
   selected=next?key(next):'';
  }
  job.timer=setTimeout(()=>{job.ready=true;paintQueue();drain()},4000);
  render();
 }else{
  sidebar();
  const updated=new Map(shown.filter(m=>job.previous.has(key(m))).map(m=>[key(m),m]));
  for(const row of document.querySelectorAll('#list .row[data-key]')){
   const message=updated.get(row.dataset.key);
   if(!message)continue;
   row.classList.toggle('unread',!on);
   row.setAttribute('aria-label',messageLabel(message));
  }
  return drain();
 }
}

