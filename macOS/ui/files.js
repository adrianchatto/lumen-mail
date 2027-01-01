'use strict';

// Only IDs and display metadata cross the bridge. Native code resolves each
// attachment or pin and decides whether its contents can be safely previewed.
const fileShelf=(()=>{
 const invoke=(op,id)=>api('pinnedFiles',id?{op,id}:{op});
 const root=$('organizer');
 const kind=f=>String(f.name||'').match(/\.([a-zA-Z0-9]{1,5})$/)?.[1].toUpperCase()||'FILE';
 const size=bytes=>!Number.isFinite(bytes)?'':bytes<1024?bytes+' B':bytes<1048576?Math.ceil(bytes/1024)+' KB':(bytes/1048576).toFixed(1)+' MB';
 const item=(f,op,description)=>{
  const type=kind(f);
  const color=type==='PDF'?'pdf':/^(PNG|JPE?G|HEIC|GIF|WEBP)$/.test(type)?'picture':'document';
  return '<button class="file-name" data-do="'+op+'" title="'+esc('Preview '+f.name)+'"><span class="file-kind '+color+'">'+type+'</span>'+
   '<span class="file-label"><strong class="cut" dir="auto">'+esc(f.name)+'</strong><small>'+esc(description)+'</small></span></button>';
 };
 function markup(files){
  if(!files.length)return '';
  return '<section class="mail-files" aria-label="Attachments">'+files.map((f,i)=>
   '<div class="file-row">'+item(f,'file-'+i,['Preview',size(f.size)].filter(Boolean).join(' · '))+
   button('saveFile-'+i,'download','Save As…')+button('pinFile-'+i,'pin','Pin to Files')+'</div>').join('')+'</section>';
 }
 let generation=0;
 function visible(){return !root.hidden&&root.classList.contains('file-shelf')}
 async function open(){
  if(editing)finish();
  window.organizer.hide();selection.clear();setSpace('Files');
  root.className='organizerPane file-shelf';root.hidden=false;
  root.innerHTML='<header class="orgHead"><div><div class="orgEyebrow">Quick access</div><h1>Pinned files</h1></div>'+
   action('pickFiles','Pin files…','primary','pin')+button('Mail','x','Back to mail')+'</header>'+
   '<div class="file-info">Keep an encrypted copy on this device. Changes to the original won’t affect your pin.</div>'+
   '<div class="shelf-search">'+icon('search',16)+'<input type="search" aria-label="Search pinned files" placeholder="Search pinned files" autocomplete="off"><small></small></div>'+
   '<div class="shelf-results" role="status">Loading files…</div>';
  root.scrollTop=0;
  root.querySelector('input').oninput=draw;
  await refresh();
 }
 let pins=[];
 function draw(){
  if(!visible())return;
  const term=root.querySelector('input').value.trim().toLowerCase();
  const rows=pins.filter(f=>f.name.toLowerCase().includes(term));
  root.querySelector('.shelf-search small').textContent=pins.length+(pins.length===1?' file':' files')+' · '+size(pins.reduce((v,f)=>v+(f.size||0),0));
  root.querySelector('.shelf-results').innerHTML=rows.map(f=>{
   const i=pins.indexOf(f);
   return '<div class="file-row">'+item(f,'openPin-'+i,[f.source==='mail'?'From mail':'From this device',size(f.size)].filter(Boolean).join(' · '))+
    action('mailPin-'+i,'Attach','pin-action','clip')+action('savePin-'+i,'Save As…','pin-action','download')+
    button('removePin-'+i,'pin','Unpin '+f.name,'pinned')+'</div>';
  }).join('')||(term?empty('search','No matches','Try another filename.'):
   '<div class="no-files">'+icon('folder',36)+'<h2>Your files, within reach</h2><p>Pin an attachment from a message or choose a file from your computer or cloud drive.</p>'+action('pickFiles','Choose files…','stroke','clip')+'</div>');
 }
 async function refresh(){
  const g=++generation;
  try{
   const result=await invoke('list');
   if(visible()&&g===generation){pins=result;draw()}
  }catch(e){if(visible()&&g===generation)root.querySelector('.shelf-results').textContent=e.message}
 }
 async function pickPin(){
  const draft=editing;
  if(!draft)return;
  const items=await invoke('list');
  if(editing!==draft||activeSend)return;
  modal('<div class="flex"><strong class="settingsTitle">Attach a pinned file</strong><span class="space"></span>'+button('close','x','Close')+'</div>'+
   '<div class="pinned-choices">'+(items.map((f,i)=>item(f,'choosePin-'+i,size(f.size))).join('')||
    '<p>Pin attachments or local files in Files to reuse them here.</p>')+'</div>'+action('browseDisk','Choose another file…','stroke','clip'));
  $('overlay').querySelectorAll('[data-do^="choosePin-"]').forEach((el,i)=>el.dataset.pin=items[i].id);
 }
 let pending=false;
 async function handle(cmd,arg,el){
  if(pending)return;
  pending=true;
  const draft=editing;
  const row=el?.closest('.file-row');
  const nativeDialog=['pickFiles','file','saveFile','openPin','savePin'].includes(cmd);
  const focusScope=nativeDialog&&(root.contains(el)?root:$('reader'));
  const message=focusScope===$('reader')?current():null;
  if(nativeDialog)el?.focus({preventScroll:true});
  const opener=focusScope&&rememberFocus(focusScope);
  if(row)row.setAttribute('aria-busy','true');
  try{
   if(cmd==='attachPin')return await pickPin();
   if(cmd==='Files')return await open();
   if(cmd==='pickFiles'){
    const result=await invoke('pick');
    const changed=result.length!==pins.length||result.some((file,i)=>file.id!==pins[i].id);
    if(visible()&&changed){generation++;pins=result;root.querySelector('input').value='';draw()}
    return;
   }
   if(['file','saveFile','pinFile'].includes(cmd)){
    const m=current(),f=m?.files[+arg];
    if(!f)return;
    if(!connected){account('Connect to open attachments from iCloud.');return}
    if(!m.uid||!m.valid||!Number.isInteger(f.index)){toast('Refreshing the mailbox. Try the attachment again.');await sync(m.box);return}
    if(m.partial){toast('Wait for the full message to load.');return}
    const mode=cmd==='file'?'preview':cmd==='saveFile'?'save':'pin';
    const result=await api('file',{...refs(m),index:f.index,mode});
    if(mode==='save'&&result)toast('Attachment saved.');
    if(mode==='pin'&&result){pins=result;toast('Pinned to Files.','Files','View')}
    return;
   }
   const id=cmd==='choosePin'?el.dataset.pin:cmd==='confirmUnpin'?el.dataset.pin:pins[+arg]?.id;
   if(!id)throw Error('This pin is unavailable. Open Files to refresh.');
   if(cmd==='removePin'){
    modal('<h3>Unpin this file?</h3><p>The saved copy of <b dir="auto">'+esc(pins[+arg].name)+'</b> will be removed from this device. The original file or email stays where it is.</p>'+
     action('confirmUnpin','Unpin','primary')+action('close','Cancel','more'));
    $('overlay').querySelector('[data-do=confirmUnpin]').dataset.pin=id;return;
   }
   if(cmd==='confirmUnpin'){
    closeDialog();
    pins=await invoke('unpin',id);generation++;draw();return;
   }
   if(cmd==='openPin'){await invoke('preview',id);return}
   if(cmd==='savePin'){if(await invoke('save',id))toast('File saved.');return}
   if(cmd==='mailPin'||cmd==='choosePin'){
    const f=await invoke('attach',id);
    if(editing!==draft||activeSend)return;
    if(cmd==='mailPin'){if(!visible())return;compose()}
    else {if(!el.isConnected||$('overlay').hidden)return;closeDialog()}
    attachments.push(f);showAttachments();await persist();
   }
  }finally{
   pending=false;row?.removeAttribute('aria-busy');
   if(opener&&document.activeElement===document.body&&(!message||current()&&key(current())===key(message)))restoreFocus(opener);
  }
 }
 const actions=new Set(['Files','file','saveFile','pinFile','pickFiles','openPin','savePin','mailPin','removePin','confirmUnpin','attachPin','choosePin']);
 return {markup,handle,actions,visible};
})();

// Composer quotes are separate. For pasted mail, stop at a conventional
// signature or forwarding delimiter and skip any quoted lines.
function mentionsAttachment(draft){
 const lines=[];
 for(const line of (draft.body||'').split(/\r?\n/)){
  if(/^\s*(?:--\s*|[-_]{2,}\s*(?:original|forwarded) message\s*[-_]{2,}|On .{1,500} wrote:|Begin forwarded message:)\s*$/i.test(line))break;
  if(!/^\s*>/.test(line))lines.push(line);
 }
 const text=[draft.subject===draft.inheritedSubject?'':draft.subject,...lines].join('\n');
 return text.split(/[\n.!?;]|\s+but\s+/i).some(part=>{
  const phrase=part.replace(/[’‘]/g,"'")
   .replace(/\b(?:(?:please|kindly)|(?:can|could|will|would) you(?: please)?(?: mind)?)\s+(?:attach(?:ing)?|enclos(?:e|ing)|send(?:ing)?\b.{0,120}?\bas an attachments?)\b/gi,'')
   .replace(/\b(?:no|without|not|nothing|any|remove(?:d)? the|missing|(?:have|has|had|did|do|could|can|would|is|was)n?'t|won't|can't|cannot)\s+(?:an?\s+|the\s+)?(?:file\s+)?(?:attach(?:ments?|ed|ing)?|enclos(?:ed|ing|ures?))\b/gi,'');
  return /\b(?:attach(?:ed|ing|ments?)?|enclos(?:ed|ing|ures?)|please see (?:the )?(?:file|pdf|document|spreadsheet|photo)s? (?:below|included)|please find (?:the |my |our )?(?:files?|pdfs?|documents?|spreadsheets?|photos?))\b/i.test(phrase);
 });
}
