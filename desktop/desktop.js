'use strict';
window.lumenClient=(()=>{
 const pending=new Map();
 let next=0;
 const win=window.chrome?.webview;
 function transport(request){
  const id=++next;
  return new Promise((resolve,reject)=>{
   pending.set(id,{resolve,reject});
   try{
    const packet=JSON.stringify({id,request});
    if(win)win.postMessage(packet);
    else window.webkit.messageHandlers.lumen.postMessage(packet);
   }catch(e){pending.delete(id);reject(e)}
  })
 }
 window.lumenReply=msg=>{
  const callback=pending.get(msg.id);
  if(!callback)return;
  pending.delete(msg.id);
  if(msg.error)callback.reject(Error(msg.error));
  else callback.resolve(msg.result);
 };
 win?.addEventListener('message',event=>window.lumenReply(event.data));
 function promptAccount(){
  const dialog=document.createElement('dialog');
  dialog.className='portable-login';
  dialog.innerHTML='<form autocomplete="off"><h3>Connect iCloud Mail</h3><p>Use a password generated for Buddha Mail at account.apple.com. Keep your main Apple password private.</p>'+
   '<label>Email<input type="email" required name="address" placeholder="name@icloud.com" spellcheck="false"></label>'+
   '<label>App-specific password<input type="password" name="pass" required autocomplete="off" placeholder="xxxx-xxxx-xxxx-xxxx"></label>'+
   '<div class="flex"><span class="space"></span><button type="button" class="stroke">Cancel</button><button class="primary" type="submit">Connect</button></div></form>';
  document.body.append(dialog);
  const form=dialog.querySelector('form');
  form.elements.address.value=state.user||'';
  form.elements.address.readOnly=!!state.user;
  return new Promise(resolve=>{
   const finish=value=>{form.reset();dialog.close();dialog.remove();resolve(value)};
   form.onsubmit=e=>{
    e.preventDefault();
    finish({address:form.elements.address.value.trim(),password:form.elements.pass.value.trim()});
   };
   form.querySelector('button[type=button]').onclick=()=>finish(null);
   dialog.oncancel=e=>{e.preventDefault();finish(null)};
   dialog.showModal();
   form.elements[state.user?'pass':'address'].focus();
  });
 }
 async function postMessage(request){
  if(request.action==='connect'||request.action==='reconnect'){
   const auth=await promptAccount();
   if(!auth)return false;
   return transport({...request,...auth,action:'connect'})
  }
  if(request.action==='disconnect'&&!window.confirm('Remove the saved iCloud password? Your encrypted local mail and drafts will remain on this computer.'))return false;
  if(request.action==='organizer')throw Error('Use Notes or Reminders on iCloud.com.');
  return transport(request);
 }
 document.addEventListener('keydown',e=>{
  if(document.querySelector('.portable-login')){e.stopImmediatePropagation();return}
  if(e.ctrlKey&&!e.altKey&&!e.shiftKey){
   const key=e.key.toLowerCase();
   if(['n','k','f','r',','].includes(key)){e.preventDefault();shortcut(key);return}
  }
 },true);
 function webOrganizer(kind){
  const url=kind==='Tasks'?'https://www.icloud.com/reminders/':'https://www.icloud.com/notes/';
  return transport({action:'link',url}).catch(fail);
 }
 // Only the native Mac shell has the privacy-filtered remote image loader.
 function localTasks(){
  return (state.localTasks||[]).filter(t=>t.account===state.user);
 }
 async function task(op,fields={}){
  if(!state.user)throw new Error('Connect a mail account to use tasks.');
  if(op==='task.lists')return [{id:'device',title:'On this computer'}];
  if(op==='task.list')return {items:localTasks()};
  const before=state.localTasks||[];
  const item=localTasks().find(t=>t.id===fields.id);
  let next;
  if(op==='task.create'){
   next={id:Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-'),account:state.user,
    title:fields.title,due:fields.due||'',completed:false};
  }else if(!item)throw new Error('Refresh your tasks and try again.');
  else if(op==='task.update'){
   next={...item,title:fields.title};
   if(fields.due!==undefined){next.due=fields.due;next.alerted=false}
  }else if(op==='task.complete')next={...item,completed:fields.completed};
  else throw new Error('Unknown task operation.');
  state.localTasks=item?before.map(t=>t===item?next:t):[...before,next];
  try{await save()}catch(error){state.localTasks=before;throw error}
  return true;
 }
 setInterval(()=>{
  if(!loaded||!connected||document.hidden||!$('toast').hidden)return;
  const due=localTasks().find(t=>!t.completed&&!t.alerted&&Date.parse(t.due)<=Date.now());
  if(!due)return;
  toast('Reminder: '+due.title,'Tasks','View tasks');
  due.alerted=true;
  save().catch(()=>{due.alerted=false});
 },10000);
 return {postMessage,webOrganizer,task,remoteImages:false,ready(){
  if(document.querySelector('[data-do=login]')&&typeof inboxGoal==='function'&&window.senderReview&&window.domainGate)
   transport({action:'checkReady'}).catch(()=>{});
 }};
})();
