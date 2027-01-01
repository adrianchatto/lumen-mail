'use strict';
(()=>{
 const root=$('organizer'),find=s=>root.querySelector(s);
 const localTasks=!!window.lumenClient;
 const linkedDrafts=new Map();
 let kind='Tasks',source=null,sourceKey='',account='',showCompleted=false;
 let listId='',proposedId='',editingListId='',destinations=[],items=[],editingItem=null,noteReady=false;
 let generation=0,loading=false,writing=false,blocked=false;
 const tasks=()=>kind==='Tasks';
 const service=()=>tasks()?localTasks?'Buddha Mail':'Apple Reminders':'Apple Notes';
 const prefix=()=>tasks()?'task.':'note.';
 const form=()=>find('.orgForm');
 const browsePicker=()=>find('[data-org=list]');
 const status=text=>{find('.orgStatus').textContent=text};
 const label=list=>list.title+(list.account?' · '+list.account:'');
 const writable=list=>list.writable!==false;
 const destinationTitle=()=>tasks()?'Reminder list':'Notes folder';
 const alerts=()=>localTasks?'Due alerts appear in Buddha Mail while it’s open, visible and connected to iCloud Mail.':
  'Apple Reminders handles due alerts using your Reminders notification settings.';
 async function invoke(op,fields={}){
  const data=tasks()&&localTasks?await window.lumenClient.task(op,fields):await api('organizer',{op,...fields});
  if(data?.failure)throw Object.assign(new Error(data.message),{code:data.failure});
  return data;
 }
 const shortDate=iso=>iso?new Date(iso).toLocaleString('en-GB',{dateStyle:'medium',timeStyle:'short'}):'';
 function localDate(iso){
  if(!iso)return '';
  const date=new Date(iso);
  return new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,16);
 }
 function context(){
  if(!source)return '';
  return [source.subject,'From '+source.fromAddr,when(source.date,true),source.mid?'Message-ID '+source.mid:''].filter(Boolean).join('\n');
 }
 function buttonHTML(op,title,style=''){
  return '<button type="button" class="'+style+'" data-org="'+op+'">'+esc(title)+'</button>';
 }
 function show(name,message){
  if(account!==state.user){linkedDrafts.clear();account=state.user}
  showCompleted=false;kind=name;source=message||null;listId='';editingItem=null;items=[];
  proposedId='';destinations=[];blocked=false;loading=false;
  sourceKey=source?JSON.stringify([kind,source.mid||key(source)]):'';
  const heading=tasks()&&!localTasks?'Reminders':kind;
  root.hidden=false;root.className='organizerPane';root.setAttribute('aria-labelledby','orgHeading');
  root.innerHTML='<header class="orgHead"><div><div class="orgEyebrow">'+service()+'</div><h1 id="orgHeading">'+heading+'</h1></div>'+
   '<button type="button" data-org="close" aria-label="Back to mail" class="orgClose">'+icon('x',21)+'</button></header>'+
   (source?'<div class="orgSource">From mail <b>'+esc(source.subject||'(No subject)')+'</b>'+buttonHTML('openmail','Open message')+'</div>':'')+
   '<div class="orgTools"><select data-org="list" aria-label="Browse '+destinationTitle().toLowerCase()+'s"></select>'+
   '<button type="button" class="icon" data-org="refresh" aria-label="Refresh '+destinationTitle().toLowerCase()+'s">'+icon('refresh')+'</button>'+
   '<div class="orgActions">'+buttonHTML('add',tasks()?(localTasks?'New task':'New reminder'):'New note','orgAdd')+
   (tasks()?buttonHTML('schedule',localTasks?'Schedule local reminder':'Schedule reminder','orgAdd'):'')+'</div>'+
   (tasks()&&localTasks?buttonHTML('cloudTasks','Open iCloud Reminders','orgNative'):
    buttonHTML('openApp','Open '+service(),'orgNative'))+'</div>'+
   '<p class="orgHelp">'+(tasks()?localTasks?'Tasks are saved on this computer. '+alerts():'Reminders are saved to the Apple Reminders list you choose.':
    'Notes are saved to the Apple Notes folder you choose. Shared folders may be visible to others.')+'</p>'+
   '<div class="orgRecovery" hidden><p role="alert"></p><div>'+buttonHTML('settings','Open System Settings','orgNative')+
   buttonHTML('retry','Retry access','orgNative')+'</div></div>'+
   '<form class="orgForm" hidden><label>Title <input name="title" placeholder="'+(tasks()?'Reminder title':'Note title')+'" required></label>'+
   '<div class="orgDestinationPicker"><label for="orgDestination">'+destinationTitle()+'</label><select id="orgDestination" name="destination"></select></div>'+
   '<div class="orgOriginal" role="region" aria-label="Original note" tabindex="0" hidden></div><textarea name="body" aria-label="Note text"></textarea>'+
   '<div class="orgDue"><label>Remind me at <input name="due" type="datetime-local" aria-describedby="orgAlertConditions"></label>'+
   '<p id="orgAlertConditions">'+(tasks()?alerts():'')+'</p></div>'+
   '<div class="orgSaveRow"><div id="orgSaveDestination"></div><div class="flex">'+
   '<button type="submit" class="orgSave" aria-describedby="orgSaveDestination'+(tasks()?' orgAlertConditions':'')+'">Save</button>'+buttonHTML('cancel','Cancel')+'</div></div></form>'+
   '<div class="orgSummary"><div class="orgStatus" role="status"></div><button type="button" data-org="history" hidden>Show completed</button></div><div class="orgItems"></div>';
  root.scrollTop=0;
  if(source)edit(null,false);
  load(true);
 }
 function display(){
  if(tasks())items.sort((a,b)=>Number(a.completed)-Number(b.completed)||(Date.parse(a.due)||Infinity)-(Date.parse(b.due)||Infinity));
  const noun=tasks()?'item':'note';
  const active=tasks()?items.filter(item=>!item.completed).length:items.length;
  const history=find('[data-org=history]');
  const destination=destinations.find(list=>list.id===listId);
  const canWrite=destination&&writable(destination);
  history.hidden=!tasks()||active===items.length;
  history.textContent=showCompleted?'Hide completed':'Show completed';
  status(active+(tasks()?' active ':' ')+noun+(active===1?'':'s'));
  find('.orgItems').innerHTML=items.map((item,i)=>{
   if(tasks()&&item.completed&&!showCompleted)return '';
   const title=esc(item.title||'Untitled');
   const toggle=tasks()?'<button type="button" class="orgCheck" data-org="complete" aria-label="'+
    (item.completed?'Reopen ':'Complete ')+title+'"'+(canWrite?'':' disabled')+'>'+(item.completed?'✓':'')+'</button>':icon('draft',19);
   const due=item.due?'<small>'+esc(shortDate(item.due))+'</small>':'';
   const section=x=>x.completed?'Completed':x.due?'Scheduled reminders':'Tasks';
   const heading=tasks()&&(!i||section(item)!==section(items[i-1]))?'<h3>'+section(item)+'</h3>':'';
   return heading+'<article data-index="'+i+'" class="orgTask '+(item.completed?'done':'')+'">'+toggle+
    '<button type="button" class="orgTitle" data-org="edit"><strong>'+title+'</strong>'+due+'</button>'+
    buttonHTML('edit',tasks()?'Edit':'Read','orgNoteEdit')+'</article>';
  }).join('')||'<div class="orgEmpty">'+(tasks()?'No active tasks or reminders here.':'No notes here yet.')+'</div>';
 }
 function selectOptions(select,options,id){
  const selected=options.some(list=>list.id===id);
  const rows=options.map(list=>new Option(label(list)+(writable(list)?'':' (read only)'),list.id));
  if(!selected)rows.unshift(new Option(tasks()?'Choose a list':'Choose a folder',''));
  select.replaceChildren(...rows);
  select.value=selected?id:'';
 }
 function populatePickers(){
  const available=destinations.filter(writable);
  if(!destinations.some(list=>list.id===listId))listId=destinations[0]?.id||'';
  if(!proposedId)proposedId=available.find(list=>list.id===listId)?.id||available[0]?.id||'';
  selectOptions(browsePicker(),destinations,listId);
  selectOptions(form().elements.destination,available,proposedId);
 }
 function updateControls(){
  const f=form(),creating=!f.hidden&&!editingItem;
  const destination=destinations.find(list=>list.id===(creating?proposedId:editingListId));
  const canSave=destination&&writable(destination)&&!blocked&&!loading&&!writing&&(!editingItem||tasks()||noteReady);
  browsePicker().disabled=!f.hidden||writing||blocked||!destinations.length;
  find('[data-org=refresh]').setAttribute('aria-disabled',String(loading||writing));
  find('[data-org=add]').disabled=!f.hidden||loading||writing||blocked||!destinations.some(writable);
  const schedule=find('[data-org=schedule]');
  if(schedule)schedule.disabled=find('[data-org=add]').disabled;
  f.elements.destination.disabled=loading||writing||blocked||!destinations.some(writable);
  for(const name of ['title','due','body'])f.elements[name].disabled=writing;
  f.querySelector('[data-org=cancel]').disabled=writing;
  find('.orgItems').inert=!f.hidden||writing;
  const save=find('.orgSave');
  save.disabled=!canSave;
  save.textContent=editingItem?'Save changes':tasks()?(localTasks&&!f.elements.due.value?'Save task':'Save reminder'):'Save note';
  find('.orgDestinationPicker').hidden=localTasks||!!editingItem;
  let detail='';
  if(destination)detail=localTasks?'Saves on this computer.':service()+' · '+label(destination)+(writable(destination)?'':' (read only)');
  else if(!loading)detail=tasks()?'Choose a list you can edit to save.':'Choose a folder you can edit to save.';
  if(creating&&source&&tasks()&&!localTasks)detail+=' Includes message details in the reminder’s notes.';
  find('#orgSaveDestination').textContent=detail;
 }
 function clearFailure(){
  find('.orgRecovery').hidden=true;
  find('.orgRecovery p').textContent='';
 }
 function showFailure(error,focusRecovery=false){
  const denied=error.code==='permission';
  blocked=denied||error.code==='restricted';
  if(blocked){
   destinations=[];find('.orgItems').replaceChildren();
   selectOptions(browsePicker(),[],'');selectOptions(form().elements.destination,[],'');
  }
  const recovery=find('.orgRecovery'),settings=find('[data-org=settings]'),retry=find('[data-org=retry]');
  settings.hidden=!denied;retry.hidden=error.code==='restricted';
  retry.textContent=denied?'Retry access':'Refresh and try again';
  recovery.hidden=false;recovery.querySelector('p').textContent=error.message||String(error);
  updateControls();
  if(focusRecovery)(settings.hidden?retry.hidden?find('[data-org=close]'):retry:settings).focus();
 }
 async function load(reloadLists=false,focusAfter='',announcement=''){
  const g=++generation;
  loading=true;clearFailure();updateControls();
  find('[data-org=history]').hidden=true;find('.orgItems').replaceChildren();
  status('Loading '+(tasks()?'reminders':'notes')+'…');
  try{
   if(reloadLists){
    const lists=await invoke(prefix()+(tasks()?'lists':'folders'));
    if(g!==generation)return;
    blocked=false;destinations=lists;populatePickers();
   }
   if(listId){
    const result=await invoke(prefix()+'list',tasks()?{listId}:{folderId:listId});
    if(g!==generation)return;
    items=result.items||[];display();
   }else status(tasks()?(localTasks?'No tasks here yet.':'Create a list in Apple Reminders to get started.'):'Create a folder in Apple Notes to get started.');
   if(announcement)status(announcement);
   if(editingItem&&!tasks()&&!noteReady&&!await readNote(editingItem))return;
  }catch(error){
   if(g!==generation)return;
   status('');showFailure(error,!!focusAfter||(!form().hidden&&document.activeElement===document.body));
   return;
  }finally{
   if(g===generation){loading=false;updateControls()}
  }
  if(g!==generation)return;
  if(focusAfter==='retry'){
   const f=form(),destination=f.elements.destination;
   (f.hidden?find('[data-org=refresh]'):editingItem||destination.disabled?f.elements.title:destination).focus();
  }else if(focusAfter==='saved')focusListControl();
 }
 function focusListControl(){
  const add=find('[data-org=add]');
  (add.disabled?find('[data-org=refresh]'):add).focus();
 }
 function closeForm(){
  editingItem=null;editingListId='';noteReady=false;form().hidden=true;
  updateControls();
 }
 async function readNote(item){
  const f=form(),original=find('.orgOriginal');
  original.hidden=false;original.textContent='Opening note…';
  try{
   const note=await invoke('note.read',{id:item.id});
   if(item!==editingItem||!f.isConnected)return;
   original.textContent=note.body||'Empty note';noteReady=true;
   updateControls();return true;
  }catch(error){
   if(item!==editingItem||!f.isConnected)return;
   original.hidden=true;showFailure(error,true);return false;
  }
 }
 function edit(item,focus=true){
  const f=form(),{title,body,due}=f.elements;
  const prior=item?null:linkedDrafts.get(sourceKey);
  editingItem=item;editingListId=item?listId:'';noteReady=false;f.hidden=false;f.reset();
  find('.orgOriginal').hidden=true;
  title.value=prior?.title??item?.title??source?.subject??'';
  due.value=prior?.due??localDate(item?.due);due.dataset.original=due.value;
  find('.orgDue').hidden=!tasks();body.hidden=tasks();
  body.placeholder=item?'Append text to this note…':'Write a note…';
  if(!tasks()&&!item&&source)body.value=prior?.body??context()+'\n\n';
  if(!item){proposedId=prior?.destination||listId;populatePickers()}
  updateControls();
  if(focus)title.focus();
  if(item&&!tasks())readNote(item);
 }
 async function write(op,payload){
  const id=sourceKey,g=generation;
  writing=true;root.setAttribute('aria-busy','true');clearFailure();updateControls();status('Saving…');
  let saved=false;
  try{
   await invoke(op,payload);saved=true;
   if(g!==generation)return;
   if(id)linkedDrafts.delete(id);
   if(!editingItem&&(payload.listId||payload.folderId))listId=payload.listId||payload.folderId;
   populatePickers();
   closeForm();
  }catch(error){
   if(g===generation){status('');showFailure(error,true)}
  }finally{
   writing=false;root.removeAttribute('aria-busy');
   if(g===generation)updateControls();
  }
  if(saved&&g===generation){
   const chosen=destinations.find(list=>list.id===listId);
   const announcement=op.endsWith('.complete')?'Reminder updated.':localTasks?'Saved on this computer.':
    'Saved in '+service()+' · '+label(chosen)+'.';
   await load(false,'saved',announcement);
  }
 }
 root.addEventListener('submit',event=>{
  event.preventDefault();
  const f=event.target;
  if(writing||find('.orgSave').disabled)return;
  const {body,due}=f.elements,title=f.elements.title.value.trim(),item=editingItem;
  if(!title){f.elements.title.focus();return}
  if(tasks()){
   const fields={title,listId:item?editingListId:proposedId};
   if(!item||due.value!==due.dataset.original)fields.due=due.value?new Date(due.value).toISOString().replace(/\.\d{3}Z$/,'Z'):'';
   if(item)fields.id=item.id;
   else if(!localTasks)fields.context=context();
   write(item?'task.update':'task.create',fields);
  }else if(item)write('note.update',{id:item.id,folderId:editingListId,title,append:body.value,originalTitle:item.title});
  else write('note.create',{folderId:proposedId,title,body:body.value});
 });
 root.addEventListener('change',event=>{
  const field=event.target;
  if(field===browsePicker()){listId=field.value;load()}
  if(field.name==='destination'){proposedId=field.value;updateControls()}
  if(field.name==='due')updateControls();
 });
 root.addEventListener('click',event=>{
  const button=event.target.closest('button[data-org]');if(!button||writing)return;
  const item=items[Number(button.closest('article')?.dataset.index)];
  switch(button.dataset.org){
   case 'history':showCompleted=!showCompleted;display();break;
   case 'close':run('Mail').catch(fail);break;
   case 'openmail':openLinkedMail(source?.mid||source?.id,true);break;
   case 'cloudTasks':window.lumenClient.webOrganizer('Tasks');break;
   case 'openApp':invoke(prefix()+'open').catch(fail);break;
   case 'settings':invoke(prefix()+'settings').catch(fail);break;
   case 'refresh':if(!loading)load(true);break;
   case 'retry':load(true,'retry');break;
   case 'cancel':
    if(sourceKey)linkedDrafts.delete(sourceKey);
    closeForm();focusListControl();break;
   case 'schedule':edit(null);form().elements.due.value=localDate(Date.now()+3600000);updateControls();break;
   case 'add':edit(null);break;
   case 'edit':if(item)edit(item);break;
   case 'complete':if(item)write('task.complete',{listId,id:item.id,completed:!item.completed});break;
  }
 });
 window.organizer={show,get writing(){return writing},hide(){
  if(sourceKey&&source&&account===state.user&&!form().hidden&&!editingItem){
   const {title,body,due}=form().elements;
   linkedDrafts.set(sourceKey,{title:title.value,body:body.value,due:due.value,destination:proposedId});
  }
  generation++;root.hidden=true;root.replaceChildren();items=[];editingItem=null;source=null;sourceKey='';
 }};
})();
