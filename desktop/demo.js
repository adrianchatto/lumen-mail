'use strict';

// A separate mailbox view. The data and controls have no native bridge or profile state.
window.mailDemo=(()=>{
 const messages=[
  {name:'Mina Ellis',address:'mina@willow.example',subject:'A table for Saturday',time:'09:24',unread:true,body:'Hi there,\n\nI booked the long table by the window for Saturday at 12:30. The café is right next to the station, so there’s no need to rush for a bus.\n\nWould you bring the little blue sketchbook? I’d love to see what you’ve been drawing.\n\nMina'},
  {name:'Dev Patel',address:'dev@commonroom.example',subject:'The reading room is open again',time:'08:47',unread:true,body:'Good morning,\n\nThe reading room at the Common Room is open again. We moved the shelf of maps next to the window and found enough space for a second armchair.\n\nDrop by any afternoon this week. There’s usually tea at four.\n\nDev'},
  {name:'Fern Studio',address:'orders@fernstudio.example',subject:'Your print is ready for collection',time:'Yesterday',unread:false,body:'Hello,\n\nYour letterpress print is ready. The studio is open Thursday and Friday from 10 until 5. We’ll hold it at the front desk until next week.\n\nThanks,\nFern Studio'}
 ];
 const root=()=>$('overlay').querySelector('.sample-mail');
 function setup(message){
  if(connected||state.user||state.rows.length||reconnectMode)return false;
  modal('<section class="first-run"><header class="first-run-header"><span class="lotus-mark">'+icon('brandMark',28)+'</span><strong>Buddha Mail</strong>'+button('close','x','Close')+'</header>'+
   '<h3>Connect iCloud Mail</h3><p>Use an app-specific password to read and send mail. The Apple setup steps are beside the credential fields.</p>'+
   (message?'<p role="alert">'+esc(message)+'</p>':'')+
   '<div class="first-run-actions">'+action('login','Enter app-specific password','primary')+
   action('sampleInbox','Try a sample inbox','stroke','inbox')+'</div>'+action('icloud','Open iCloud Mail online','more')+'</section>');
  return true;
 }
 function open(){
  modal('<section class="sample-mail">'+
   '<header class="sample-header"><span class="lotus-mark">'+icon('brandMark',26)+'</span><div><h2>Sample inbox</h2><p>Fictional mail. Changes last until you exit.</p></div>'+action('close','Exit preview','stroke')+'</header>'+
   '<div class="sample-workspace"><div class="sample-list"><div class="sample-folders" role="group" aria-label="Sample folders">'+
   '<button type="button" data-sample="inbox">'+icon('inbox',16)+'Inbox</button><button type="button" data-sample="archiveFolder">'+icon('archive',16)+'Archive</button></div>'+
   '<label class="sample-search">'+icon('search',16)+'<input type="search" aria-label="Search sample mail" placeholder="Search samples" autocomplete="off"></label>'+
   '<div class="sample-results" role="group" aria-label="Sample messages"></div></div><article class="sample-reader" aria-label="Sample message"></article></div>'+
   '<div class="sample-footer"><p role="status"></p><button type="button" data-sample="undo" class="stroke" hidden>Undo</button></div></section>',{name:'Sample inbox'});
  const view=root(),search=view.querySelector('input'),list=view.querySelector('.sample-results');
  const reader=view.querySelector('.sample-reader'),status=view.querySelector('[role=status]'),undo=view.querySelector('[data-sample=undo]');
  const archived=new Set(),read=new Set(),replies=new Map();
  let folder='inbox',selected=0,lastMove=null;
  function draw(){
   const term=search.value.trim().toLowerCase();
   const visible=messages.map((_,i)=>i).filter(i=>archived.has(i)===(folder==='archiveFolder')&&
    [messages[i].name,messages[i].subject,messages[i].body].some(value=>value.toLowerCase().includes(term)));
   if(!visible.includes(selected))selected=visible[0];
   view.querySelectorAll('.sample-folders button').forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.sample===folder)));
   list.innerHTML=visible.map(i=>{
    const m=messages[i],unread=m.unread&&!read.has(i),current=i===selected;
    return '<button type="button" class="sample-row'+(current?' chosen':'')+(unread?' sample-unread':'')+'" data-sample="open" data-id="'+i+'"'+(current?' aria-current="true"':'')+
     ' aria-label="'+esc(m.name+', '+m.subject+', '+(unread?'Unread':'Read'))+'"><span class="sample-from"><strong>'+esc(m.name)+'</strong><small>'+esc(m.time)+'</small></span><span>'+esc(m.subject)+'</span></button>';
   }).join('')||'<p>'+ (term?'No matching sample messages.':'No sample messages here.')+'</p>';
   const m=messages[selected];
   reader.innerHTML=m?'<div class="sample-actions"><button type="button" class="primary" data-sample="reply">'+icon('reply',16)+'Reply</button>'+
    '<button type="button" class="stroke" data-sample="move">'+(folder==='inbox'?'Archive':'Move to Inbox')+'</button></div>'+
    '<h3 tabindex="-1">'+esc(m.subject)+'</h3><div class="sample-sender"><strong>'+esc(m.name)+'</strong><small>'+esc(m.address)+'</small></div>'+
    '<p class="sample-message">'+esc(m.body)+'</p>':'<p>Choose a sample message to read it here.</p>';
  }
  function announce(message){status.textContent=message;undo.hidden=!lastMove}
  function backToMessage(){draw();reader.querySelector('[data-sample=reply]').focus()}
  search.addEventListener('input',draw);
  view.addEventListener('click',e=>{
   const button=e.target.closest('[data-sample]');
   if(!button)return;
   switch(button.dataset.sample){
    case 'inbox':case 'archiveFolder':
     folder=button.dataset.sample;search.value='';draw();break;
    case 'open':
     selected=Number(button.dataset.id);read.add(selected);draw();reader.querySelector('h3').focus();break;
    case 'move':
     lastMove={id:selected,folder};
     if(folder==='inbox')archived.add(selected);else archived.delete(selected);
     draw();announce(folder==='inbox'?'Sample message archived.':'Sample message moved to Inbox.');undo.focus();break;
    case 'undo':
     if(lastMove.folder==='inbox')archived.delete(lastMove.id);else archived.add(lastMove.id);
     selected=lastMove.id;folder=lastMove.folder;lastMove=null;search.value='';draw();announce('Sample message restored.');
     list.querySelector('[aria-current=true]').focus();break;
    case 'reply':
     reader.innerHTML='<h3>Sample reply</h3><p>To '+esc(messages[selected].name)+'</p><label>Message<textarea rows="5" autocomplete="off" placeholder="Write a practice reply"></textarea></label>'+
      '<div class="sample-actions"><button type="button" class="primary" data-sample="done">Keep sample reply</button><button type="button" class="stroke" data-sample="cancelReply">Cancel</button></div>';
     reader.querySelector('textarea').value=replies.get(selected)||'';
     reader.querySelector('textarea').focus();break;
    case 'done':
     replies.set(selected,reader.querySelector('textarea').value);backToMessage();announce('Sample reply kept for this preview.');break;
    case 'cancelReply':backToMessage();break;
   }
  });
  draw();
 }
 return {
  isOpen:()=>Boolean(root()),
  setup,
  handle(op,opener){
   if(op!=='sampleInbox')return false;
   opener?.focus({preventScroll:true});open();return true;
  }
 };
})();
