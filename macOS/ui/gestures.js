'use strict';
// Keep the action and the originating message fixed for a single gesture.
const swipeOptions={
 archive:['Archive','archive','#198469'],trash:['Delete','trash','#ce394d'],
 read:['Read / unread','mail','#2e68d4'],pin:['Pin / unpin','pin','#7955ca'],
 later:['Snooze 1 hour','clock','#b5651d'],off:['Off','minus','#758197']
};
const defaults={left:'archive',right:'trash'};
const preference=side=>Object.hasOwn(swipeOptions,state.swipes?.[side])?state.swipes[side]:defaults[side];
function settings(){
 const options=(side)=>Object.entries(swipeOptions).map(([v,a])=>'<option value="'+v+'" '+(v===preference(side)?'selected':'')+'>'+a[0]+'</option>').join('');
 const line=side=>'<label class="setting"><span class="swipeSample" id="sample-'+side+'"></span><strong>Swipe '+side+'</strong><select id="swipe-'+side+'">'+options(side)+'</select></label>';
 modal('<div class="flex"><strong class="settingsTitle">Settings</strong><div class="space"></div>'+button('close','x','Close settings')+'</div>'+
 '<h3>Swipe actions</h3><p>Swipe across a message with two fingers or drag it with the mouse. Release after the action lights up.</p>'+
 line('left')+line('right')+'<p class="hint">Delete moves mail to Trash. Swipe actions never permanently erase mail.</p>'+
 '<div class="flex">'+action('resetSwipes','Restore defaults','textBtn')+'<div class="space"></div>'+action('applySettings','Done','primary')+'</div>'+
 '<div class="settingsAccount">'+action('account','iCloud account','textBtn','cloud')+'</div>');
 for(let side of ['left','right']){
  $('swipe-'+side).onchange=paintChoices;
 }
 paintChoices()
}
function paintChoices(){
 for(let side of ['left','right']){
  const [name,glyph,color]=swipeOptions[$('swipe-'+side).value];
  let el=$('sample-'+side);el.style.backgroundColor=color;el.innerHTML=icon(glyph,17)+icon(side,13)
 }
}
async function applySettings(){
 let old=state.swipes;
 state.swipes={left:$('swipe-left').value,right:$('swipe-right').value};
 try{await save()}catch(e){if(old)state.swipes=old;else delete state.swipes;throw e}
 $('overlay').hidden=true;toast('Swipe actions saved.')
}
function swipeAction(m,dir){
 if(!m||m.box==='Local')return 'off';
 const op=preference(dir);
 if((op==='trash'&&m.box==='Trash')||((op==='archive'||op==='later')&&m.box!=='Inbox'))return 'off';
 return op
}
let gesture=null, blockClickUntil=0;
function startSwipe(row,source){
 cancelSwipe();
 if(!row||!row.closest('#list')||!loaded||activeSend||!$('overlay').hidden||!$('pop').hidden)return;
 const m=shown.find(v=>key(v)===row.dataset.key);
 if(!m||m.box==='Local')return;
 gesture={row,source,message:m,threshold:Math.max(68,Math.min(98,row.clientWidth*.24)),dx:0,dy:0,locked:false,op:'off',armed:false};
}
function updateSwipe(dx,dy,source){
 const g=gesture;
 if(!g||g.source!==source)return;
 if(!g.row.isConnected||!$('overlay').hidden||activeSend){cancelSwipe();return}
 g.dx+=dx;g.dy+=dy;
 const ax=Math.abs(g.dx),ay=Math.abs(g.dy);
 if(!g.locked){
  if(Math.max(ax,ay)<8)return;
  if(ax<1.5*ay){cancelSwipe();return}
  g.locked=true;
  g.back=document.createElement('div');g.back.className='swipeBack';
  g.row.before(g.back);
  g.row.classList.add('sliding')
 }
 const side=g.dx>0?'right':'left',op=swipeAction(g.message,side);
 if(op!==g.op||g.side!==side){
  g.op=op;g.side=side;
  let [label,glyph,color]=swipeOptions[op];
  if(op==='pin')label=isPin(g.message)?'Unpin':'Pin';
  if(op==='read'){label=g.message.read?'Unread':'Read';glyph=g.message.read?'mail':'open'}
  if(op==='later')label=sleepy(g.message)?'Unsnooze':'1 hour';
  g.back.innerHTML='<div>'+icon(glyph,22)+'<b>'+esc(label)+'</b></div>';
  g.back.style.setProperty('--swipe',color);g.back.dataset.side=side;
 }
 g.armed=ax>=g.threshold&&op!=='off';
 g.back.hidden=op==='off';g.back.classList.toggle('armed',g.armed);
 const amount=op==='off'?0:Math.min(g.threshold+24,Math.min(ax,g.threshold)+Math.max(ax-g.threshold,0)*.23);
 g.row.style.transform='translateX('+(side==='left'?-amount:amount)+'px)';
}
function cancelSwipe(){endSwipe(false)}
function endSwipe(commit,source){
 const g=gesture;
 if(!g||source&&g.source!==source)return;
 gesture=null;
 if(!g.locked)return;
 if(g.source==='mouse')blockClickUntil=performance.now()+200;
 g.row.classList.remove('sliding');
 g.row.style.removeProperty('transform');
 g.back.remove();
 if(!commit||!g.armed||!g.row.isConnected||!$('overlay').hidden||activeSend)return;
 const m=shown.find(v=>key(v)===g.row.dataset.key);
 if(!m||m.valid!==g.message.valid||swipeAction(m,g.side)!==g.op)return;
 if(g.op==='later'){
  if(sleepy(m)){delete state.snooze[key(m)];save();render();toast('Returned to your inbox.')}
  else later(m,1);
  return
 }
 change(m,g.op).catch(fail)
}
// AppKit supplies physical direction and the finger-lift event, excluding momentum.
function trackpad(phase,x=0,y=0){
 if(phase==='begin'){startSwipe(document.elementFromPoint(x,y)?.closest('.row'),'pad');return}
 if(phase==='move')updateSwipe(x,y,'pad');
 else endSwipe(phase==='end','pad')
}
let drag=null;
$('list').addEventListener('pointerdown',e=>{
 if(e.button!==0||!e.isPrimary||e.target.closest('button'))return;
 const row=e.target.closest('.row');if(!row)return;
 startSwipe(row,'mouse');
 if(gesture)drag={x:e.clientX,y:e.clientY,id:e.pointerId};
});
window.addEventListener('pointermove',e=>{
 if(!drag||e.pointerId!==drag.id)return;
 updateSwipe(e.clientX-drag.x,e.clientY-drag.y,'mouse');drag.x=e.clientX;drag.y=e.clientY;
 if(gesture?.locked&&gesture.source==='mouse'&&!gesture.row.hasPointerCapture(e.pointerId)){
  gesture.row.setPointerCapture(e.pointerId)
 }
});
window.addEventListener('pointerup',e=>{
 if(!drag||e.pointerId!==drag.id)return;
 updateSwipe(e.clientX-drag.x,e.clientY-drag.y,'mouse');drag=null;endSwipe(true,'mouse')
});
window.addEventListener('pointercancel',()=>{drag=null;cancelSwipe()});
window.addEventListener('blur',()=>{drag=null;cancelSwipe()});
document.addEventListener('click',e=>{
 if(performance.now()<blockClickUntil&&e.target.closest('#list')&&e.detail){e.preventDefault();e.stopImmediatePropagation()}
},true);
document.addEventListener('keydown',e=>{
 if(e.key==='Escape'&&gesture){cancelSwipe();drag=null;e.stopImmediatePropagation()}
},true);
