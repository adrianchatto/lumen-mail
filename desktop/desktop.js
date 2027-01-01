'use strict';
window.lumenClient=(()=>{
 const pending=new Map();
 let next=0;
 let pickingAttachment=false;
 const win=window.chrome?.webview;
 function transport(request){
  if(window.mailDemo?.isOpen())return Promise.reject(Error('Exit the sample inbox to use your account.'));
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
  dialog.setAttribute('aria-labelledby','portable-login-title');
  dialog.innerHTML='<form autocomplete="off" novalidate><header class="login-header"><h3 id="portable-login-title"></h3>'+
   '<p>Keep your regular Apple Account password private.</p></header>'+
   '<div class="login-main"><details class="login-steps"><summary>Generate an app-specific password</summary><ol>'+
   '<li>Open your Apple Account and choose <b>Sign-In and Security</b>.</li>'+
   '<li>Choose <b>App-Specific Passwords</b>, generate one for Buddha Mail, and return here.</li></ol>'+
   '<button type="button" class="stroke" id="login-apple">Open Apple Account</button><p id="login-link-error" role="status" hidden></p></details>'+
   '<fieldset><legend class="login-legend">iCloud credentials</legend>'+
   '<label>iCloud Mail address<input type="email" required name="address" placeholder="name@icloud.com" spellcheck="false" autocapitalize="none"></label>'+
   '<label>App-specific password<input type="password" name="pass" required autocomplete="off" placeholder="xxxx-xxxx-xxxx-xxxx"></label>'+
   '<details class="login-username"><summary>Username format</summary><label>Sign in using<select name="usernameMode"><option value="full">Full email address</option><option value="short">Short username (before @)</option></select></label></details></fieldset>'+
   '<p id="login-error" role="alert" hidden></p></div>'+
   '<footer class="login-actions"><p id="login-progress" role="status" hidden>Checking your iCloud sign-in…</p>'+
   '<button type="button" class="stroke" id="login-cancel">Cancel</button><button class="primary" type="submit">Connect</button></footer></form>';
  document.body.append(dialog);
  const title=dialog.querySelector('h3');
  title.textContent=connected?'Update iCloud sign-in':'Connect iCloud Mail';
  const form=dialog.querySelector('form');
  const {address,pass,usernameMode:mode}=form.elements;
  const cancel=$('login-cancel'),submit=form.querySelector('[type=submit]'),fields=form.querySelector('fieldset');
  const error=$('login-error'),progress=$('login-progress'),username=form.querySelector('.login-username');
  address.value=state.user||'';
  address.readOnly=!!state.user;
  mode.value=usernameMode;
  username.open=connectionIssue?.code==='auth-rejected';
  const clearError=()=>{
   error.hidden=true;
   for(const field of [address,pass]){field.removeAttribute('aria-invalid');field.removeAttribute('aria-describedby')}
  };
  const report=(message,field)=>{
   error.textContent=message;error.hidden=false;
   if(field){field.setAttribute('aria-invalid','true');field.setAttribute('aria-describedby',error.id);field.focus();field.select()}
   else submit.focus();
   error.scrollIntoView({block:'nearest'});
  };
  const apple=$('login-apple'),linkError=$('login-link-error');
  apple.onclick=async()=>{
   linkError.hidden=true;
   try{if(await transport({action:'accountLink',apple:true}))return}catch{}
   linkError.textContent='Open account.apple.com in your browser and follow the steps above.';
   linkError.hidden=false;
  };
  return new Promise(resolve=>{
   const finish=value=>{
    form.reset();dialog.close();dialog.remove();
    if(!value)account();
    resolve(value);
   };
   form.onsubmit=async e=>{
    e.preventDefault();
    if(submit.disabled)return;
    clearError();
    const email=address.value.trim(),password=pass.value.trim();
    if(!/^[^@\s]+@(icloud|mac|me)\.com$/i.test(email)){
     report('Enter your primary iCloud Mail address ending in @icloud.com, @me.com or @mac.com.',address);return;
    }
    if(!/^[a-z0-9]{4}(?:-?[a-z0-9]{4}){3}$/i.test(password)){
     report('Enter the 16-character app-specific password you generated for Buddha Mail.',pass);return;
    }
    fields.disabled=cancel.disabled=submit.disabled=true;progress.hidden=false;
    let result;
    try{result=await transport({action:'connect',address:email,password,usernameMode:mode.value})}
    catch(e){result={message:e.message}}
    finally{fields.disabled=cancel.disabled=submit.disabled=false;progress.hidden=true}
    if(result?.user){finish(result);return}
    const code=result?.connectionFailure;
    if(code==='auth-rejected'){
     if(!address.readOnly)address.setAttribute('aria-describedby',error.id);
     username.open=true;
     report('iCloud rejected that sign-in. Check your iCloud Mail address and app-specific password, or try the other username format.',pass);
    }else if(code==='password-expired'){
     pass.value='';report('iCloud reported that this password expired. Generate a new app-specific password above and try again.',pass);
    }else if(code==='imap-throttled')report('iCloud limited sign-in attempts. Wait a few minutes before trying again.');
    else report(result?.message||'iCloud could not complete the sign-in. Try again.');
   };
   form.oninput=clearError;
   cancel.onclick=()=>finish(null);
   dialog.oncancel=e=>{e.preventDefault();if(!cancel.disabled)finish(null)};
   dialog.showModal();
   (state.user?pass:address).focus();
  });
 }
 async function postMessage(request){
  if(window.mailDemo?.isOpen())throw Error('Exit the sample inbox to use your account.');
  if(request.action==='connect'||request.action==='reconnect')return promptAccount();
  if(request.action==='disconnect'&&!window.confirm('Remove the saved iCloud password? Your encrypted local mail and drafts will remain on this computer.'))return false;
  if(request.action==='organizer')throw Error('Use Notes or Reminders on iCloud.com.');
  if(request.action==='attach'){
   if(pickingAttachment)return [];
   const draft=editing,attach=$('composer').querySelector('[data-do=attach]');
   pickingAttachment=true;
   try{attach.focus({preventScroll:true});return await transport(request)}finally{
    pickingAttachment=false;
    if(draft===editing&&[document.body,attach].includes(document.activeElement))restoreFocus(null,attach);
   }
  }
  return transport(request);
 }
 document.addEventListener('keydown',e=>{
  if(document.querySelector('.portable-login')){e.stopImmediatePropagation();return}
  if(e.defaultPrevented||!e.ctrlKey||e.altKey||e.metaKey||e.shiftKey||e.isComposing||!$('overlay').hidden||!$('pop').hidden)return;
  const key=e.key.toLowerCase();
  const findFromDraft=(key==='f'||key==='k')&&$('composer').contains(e.target);
  if(!findFromDraft&&e.target.closest('input,textarea,select,[contenteditable]:not([contenteditable=false])'))return;
  if(['n','k','f','r',','].includes(key)){e.preventDefault();shortcut(key)}
 },true);
 function webOrganizer(kind){
  const url=kind==='Tasks'?'https://www.icloud.com/reminders/':'https://www.icloud.com/notes/';
  return transport({action:'link',url}).catch(fail);
 }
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
 return {postMessage,webOrganizer,task,ready(){
  if(document.querySelector('[data-do=login]')&&document.querySelector('[data-do=sampleInbox]')&&typeof inboxGoal==='function'&&window.senderReview&&window.domainGate)
   transport({action:'checkReady'}).catch(()=>{});
 }};
})();
