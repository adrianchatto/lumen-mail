'use strict';
(()=>{
 const chosen=new Set();let anchor=null,mode=false;
 const rows=()=>Array.from(document.querySelectorAll('#list .row[data-key]'));
 const folderTargets=()=>Array.from(document.querySelectorAll('[data-folder]'));
 const mail=()=> shown.filter(m=>chosen.has(key(m)));
 const bulk=document.getElementById('bulk');
 function paint(){
  rows().forEach(r=>{
   const picked=chosen.has(r.dataset.key);
   r.classList.toggle('bulkSelected',picked);
   if(mode||chosen.size)r.setAttribute('aria-pressed',String(picked));
   else r.removeAttribute('aria-pressed');
   const grip=r.querySelector('.av');if(grip){grip.draggable=true;grip.title='Drag to a mailbox'}
  });
  const selectButton=document.querySelector('[data-do="selectMode"]');
  selectButton?.setAttribute('aria-pressed',String(mode));
  if(!bulk)return;bulk.hidden=!chosen.size;
  const folders=window.mailFolders?.()||[];
  bulk.innerHTML='<span class="bulkCount" role="status">'+chosen.size+' selected</span>'+['archive','trash','read','unread','pin'].map(op=>'<button data-bulk="'+op+'">'+({archive:'Archive',trash:'Trash',read:'Read',unread:'Unread',pin:'Pin'}[op])+'</button>').join('')+(folders.length?'<select data-bulk-move aria-label="Move selected mail"><option value="">Move to…</option>'+folders.map(f=>'<option>'+String(f).replaceAll('&','&amp;').replaceAll('<','&lt;')+'</option>').join('')+'</select>':'')+'<button data-bulk="clear" aria-label="Clear selection">Clear</button>';
 }
 function refresh(){const active=new Set(shown.map(key));for(const k of chosen)if(!active.has(k))chosen.delete(k);paint()}
 function clear(){chosen.clear();anchor=null;mode=false;document.querySelector('[data-do="selectMode"]')?.classList.remove('on');paint()}
 function selectAll(){rows().forEach(r=>chosen.add(r.dataset.key));paint()}
 window.selection={refresh,clear,selectAll,selected:()=>mail()};
 document.addEventListener('click',e=>{
  if(!$('overlay').hidden)return;
  const selectButton=e.target.closest('[data-do="selectMode"]');if(selectButton){mode=!mode;selectButton.classList.toggle('on',mode);if(!mode)clear();else paint();return}
  const r=e.target.closest('#list .row[data-key]');if(!r)return;
  if(e.metaKey||e.ctrlKey||(mode&&!e.shiftKey)){e.preventDefault();e.stopImmediatePropagation();if(chosen.has(r.dataset.key))chosen.delete(r.dataset.key);else chosen.add(r.dataset.key);anchor=r.dataset.key;paint()}
  else if(e.shiftKey&&anchor){e.preventDefault();e.stopImmediatePropagation();const list=rows().map(x=>x.dataset.key),a=list.indexOf(anchor),b=list.indexOf(r.dataset.key);if(a>=0&&b>=0)list.slice(Math.min(a,b),Math.max(a,b)+1).forEach(k=>chosen.add(k));paint()}
  else if(!mode){chosen.clear();anchor=r.dataset.key;paint()}
 },true);
 document.addEventListener('keydown',e=>{if(!$('overlay').hidden)return;if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='a'&&!e.target.closest('input,textarea,select,[contenteditable=true],#composer,#organizer')){if(selectAllMail())e.preventDefault()}if(e.key==='Escape'&&(chosen.size||mode)){e.preventDefault();e.stopImmediatePropagation();clear();if(!visible(document.activeElement))listStop().focus()}},true);
 bulk?.addEventListener('click',e=>{const b=e.target.closest('[data-bulk]');if(!b)return;const op=b.dataset.bulk;if(op==='clear'){clear();return}const msgs=mail();if(msgs.length)window.performMail?.(msgs,op==='trash'?'trash':op,undefined);clear()});
 bulk?.addEventListener('change',e=>{if(!e.target.matches('[data-bulk-move]')||!e.target.value)return;const msgs=mail();if(msgs.length)window.performMail?.(msgs,'move',e.target.value);clear()});
 document.addEventListener('dragstart',e=>{const grip=e.target.closest('#list .av'),r=grip?.closest('.row[data-key]');if(!r)return;if(!chosen.has(r.dataset.key)){chosen.clear();chosen.add(r.dataset.key);paint()}e.dataTransfer.setData('application/x-lumen-mail',JSON.stringify([...chosen]));e.dataTransfer.effectAllowed='move'},true);
 document.addEventListener('dragover',e=>{const el=e.target.closest('[data-folder]');if(el&&e.dataTransfer.types.includes('application/x-lumen-mail')){e.preventDefault();el.classList.add('dropTarget')}},true);
 document.addEventListener('dragleave',e=>e.target.closest('[data-folder]')?.classList.remove('dropTarget'),true);
 document.addEventListener('drop',e=>{const el=e.target.closest('[data-folder]');if(!el||!e.dataTransfer.types.includes('application/x-lumen-mail'))return;el.classList.remove('dropTarget');e.preventDefault();let dest=el.dataset.folder,allowed=window.mailFolders?.()||[];if(!allowed.includes(dest))return;let ids;try{ids=JSON.parse(e.dataTransfer.getData('application/x-lumen-mail'))}catch{return}if(!Array.isArray(ids))return;let msgs=mail().filter(m=>ids.includes(key(m)));if(msgs.length)window.performMail?.(msgs,'move',dest);clear()},true);
 document.addEventListener('dragend',()=>folderTargets().forEach(el=>el.classList.remove('dropTarget')));
})();
