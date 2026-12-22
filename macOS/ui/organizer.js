'use strict';
(()=>{
 const root=$('organizer'),find=s=>root.querySelector(s);
 let showCompleted=false;
 let kind='Tasks',listId='',source=null,items=[],generation=0,editingItem=null,writing=false;
 const tasks=()=>kind==='Tasks';
 const status=text=>{const el=find('.orgStatus');if(el)el.textContent=text};
 const invoke=(op,fields={})=>window.lumenClient?.task && tasks()?window.lumenClient.task(op,fields):api('organizer',{op,...fields});
 const shortDate=iso=>iso?new Date(iso).toLocaleString('en-GB',{dateStyle:'medium',timeStyle:'short'}):'';
 function localDate(iso){
  if(!iso)return '';
  const d=new Date(iso);
  return new Date(d.getTime()-d.getTimezoneOffset()*60000).toISOString().slice(0,16)
 }
 function context(){
  if(!source)return '';
  return [source.subject,'From '+source.fromAddr,when(source.date,true),source.mid?'Message-ID '+source.mid:''].filter(Boolean).join('\n');
 }
 function buttonHTML(op,title,style=''){
  return '<button type="button" class="'+style+'" data-org="'+op+'">'+esc(title)+'</button>';
 }
 function show(name,m){
  showCompleted=false;kind=name;source=m||null;listId='';editingItem=null;items=[];
  root.hidden=false;root.className='organizerPane';
  root.innerHTML='<header class="orgHead"><div><div class="orgEyebrow">'+(tasks()?(window.lumenClient?'On this computer · Alerts while open':'Apple Reminders'):'Apple Notes')+'</div><h1>'+name+'</h1></div>'+
   '<button data-org="close" aria-label="Back to mail" class="orgClose">'+icon('x',21)+'</button></header>'+
   (source?'<div class="orgSource">From mail &nbsp; <b>'+esc(source.subject||'(No subject)')+'</b>'+buttonHTML('openmail','Open message')+'</div>':'')+
   '<div class="orgTools"><select data-org="list" aria-label="'+(tasks()?'Reminder list':'Notes folder')+'"><option>Loading…</option></select>'+
   '<button class="icon" data-org="refresh" title="Refresh">'+icon('refresh')+'</button>'+
   '<div class="orgActions">'+buttonHTML('add',tasks()?'+ Task':'+ New note','orgAdd')+(tasks()?buttonHTML('schedule','+ Reminder','orgAdd'):'')+'</div>'+
   (tasks()?(window.lumenClient?buttonHTML('cloudTasks','iCloud Reminders','orgNative'):''):buttonHTML('openNotes','Open Apple Notes','orgNative'))+'</div>'+
   '<form class="orgForm" hidden><input name="title" aria-label="Title" placeholder="'+(tasks()?'Reminder title':'Note title')+'" required>'+
   '<div class="orgOriginal" hidden></div><textarea name="body" aria-label="Note text"></textarea>'+
   '<label class="orgDue">Remind me at <input name="due" type="datetime-local"></label>'+
   '<div class="flex"><button type="submit" class="orgSave">Save</button>'+buttonHTML('cancel','Cancel')+'</div></form>'+
   '<div class="orgSummary"><div class="orgStatus" role="status"></div><button type="button" data-org="history" hidden>Show completed</button></div><div class="orgItems"></div>';
  root.scrollTop=0;
  load(true,!!source);
 }
 function display(){
  if(tasks())items.sort((a,b)=>Number(a.completed)-Number(b.completed)||(Date.parse(a.due)||Infinity)-(Date.parse(b.due)||Infinity));
  const noun=tasks()?'item':'note';
  const active=tasks()?items.filter(item=>!item.completed).length:items.length;
  const history=find('[data-org=history]');
  history.hidden=!tasks()||active===items.length;
  history.textContent=showCompleted?'Hide completed':'Show completed';
  status(active+(tasks()?' active ':' ')+noun+(active===1?'':'s'));
  find('.orgItems').innerHTML=items.map((item,i)=>{
   if(tasks()&&item.completed&&!showCompleted)return '';
   const title=esc(item.title||'Untitled');
   const toggle=tasks()?'<button class="orgCheck" data-org="complete" aria-label="'+(item.completed?'Reopen':'Complete')+' reminder">'+(item.completed?'✓':'')+'</button>':icon('draft',19);
   const due=item.due?'<small>'+esc(shortDate(item.due))+'</small>':'';
   const section=x=>x.completed?'Completed':x.due?'Scheduled reminders':'Tasks';
   const heading=tasks()&&(!i||section(item)!==section(items[i-1]))?'<h3>'+section(item)+'</h3>':'';
   return heading+'<article data-index="'+i+'" class="orgTask '+(item.completed?'done':'')+'">'+toggle+
    '<button class="orgTitle" data-org="edit"><strong>'+title+'</strong>'+due+'</button>'+
    buttonHTML('edit',tasks()?'Edit':'Read','orgNoteEdit')+'</article>'
  }).join('')||'<div class="orgEmpty">'+(tasks()?'No active tasks or reminders.':'No notes here yet.')+'</div>';
 }
 async function load(reloadLists=false,create=false){
  const g=++generation;
  const sel=find('[data-org=list]'),add=find('[data-org=add]');
  find('[data-org=history]').hidden=true;
  add.disabled=true;sel.disabled=true;find('.orgItems').replaceChildren();
  status('Loading '+kind.toLowerCase()+'…');
  try{
   if(reloadLists){
    const lists=await invoke(tasks()?'task.lists':'note.folders');
    if(g!==generation)return;
    sel.replaceChildren(...lists.map(l=>new Option(l.title,l.id)));
    if(lists.some(l=>l.id===listId))sel.value=listId;
   }
   listId=sel.value;
   if(!listId){status(tasks()?'Create a list in Reminders to get started.':'Create a folder in Notes to get started.');return}
   sel.disabled=false;add.disabled=!find('form').hidden;
   if(create)edit(null);
   const result=await (tasks()?invoke('task.list',{listId}):invoke('note.list',{folderId:listId}));
   if(g!==generation)return;
   items=result.items||[];display();
  }catch(e){if(g===generation)status(e.message||String(e))}
 }
 function closeForm(){
  editingItem=null;find('form').hidden=true;
  find('[data-org=list]').disabled=false;find('[data-org=refresh]').disabled=false;find('[data-org=add]').disabled=false;find('.orgItems').inert=false;
 }
 async function edit(item){
  if(writing)return;
  const f=find('form'),title=f.elements.title,body=f.elements.body,due=f.elements.due,original=find('.orgOriginal');
  editingItem=item;f.hidden=false;f.reset();
  find('[data-org=list]').disabled=!!item;find('[data-org=refresh]').disabled=true;find('[data-org=add]').disabled=true;find('.orgItems').inert=true;
  original.hidden=true;original.textContent='';
  title.value=item?.title||source?.subject||'';
  due.value=localDate(item?.due);due.dataset.original=due.value;
  find('.orgDue').hidden=!tasks();body.hidden=tasks();
  body.placeholder=item?'Append text to this note…':'Write a note…';
  if(!tasks()&&!item&&source)body.value=context()+'\n\n';
  find('.orgSave').disabled=false;
  find('.orgSave').textContent=item?'Save changes':tasks()?'Save':'Save note';
  root.scrollTop=0;
  if(item&&!tasks()){
   original.hidden=false;original.textContent='Opening note…';find('.orgSave').disabled=true;
   try{
    const note=await invoke('note.read',{id:item.id});
    if(item!==editingItem||!f.isConnected)return;
    original.textContent=note.body||'Empty note';find('.orgSave').disabled=false;
   }catch(e){original.textContent=e.message||String(e)}
  }else title.focus()
 }
 async function write(op,payload){
  if(writing)return;
  const g=generation;
  writing=true;root.inert=true;status('Saving…');
  try{
   await invoke(op,payload);
   if(g!==generation)return;
   closeForm();source=null;find('.orgSource')?.remove();
   await load();
  }catch(e){if(g===generation)status(e.message||String(e))}
  finally{root.inert=false;writing=false}
 }
 root.addEventListener('submit',e=>{
  e.preventDefault();
  const f=e.target,title=f.elements.title.value.trim(),body=f.elements.body.value,due=f.elements.due;
  if(!title){f.elements.title.focus();return}
  const item=editingItem;
  if(tasks()){
   const p={title,listId};
   if(!item||due.value!==due.dataset.original)p.due=due.value?new Date(due.value).toISOString().replace(/\.\d{3}Z$/,'Z'):'';
   if(item)p.id=item.id;else p.context=context();
   write(item?'task.update':'task.create',p);
  }else if(item)write('note.update',{id:item.id,title,append:body,originalTitle:item.title});
  else write('note.create',{folderId:listId,title,body});
 });
 root.addEventListener('change',e=>{
  if(e.target.matches('[data-org=list]')){listId=e.target.value;load()}
 });
 root.addEventListener('click',e=>{
  const b=e.target.closest('button[data-org]');if(!b||writing)return;
  const op=b.dataset.org,item=items[Number(b.closest('article')?.dataset.index)];
  switch(op){
   case 'history':showCompleted=!showCompleted;display();break;
   case 'close':showMail();break;
   case 'openmail':openLinkedMail(source?.mid||source?.id);break;
   case 'cloudTasks':window.lumenClient.webOrganizer('Tasks');break;
   case 'openNotes':invoke('note.open').catch(fail);break;
   case 'refresh':load(true);break;
   case 'cancel':closeForm();break;
   case 'schedule':
    if(!find('[data-org=add]').disabled){edit(null);find('[name=due]').value=localDate(Date.now()+3600000)}
    break;
   case 'add':edit(null);break;
   case 'edit':edit(item);break;
   case 'complete':if(item)write('task.complete',{listId,id:item.id,completed:!item.completed});break;
  }
 });
 window.organizer={show,hide(){generation++;root.hidden=true;root.replaceChildren();items=[];editingItem=null;source=null}};
})();

