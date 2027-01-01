const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const source=file=>fs.readFileSync(path.join(__dirname,'..',file),'utf8');
(async()=>{
const m={id:'one',uid:1,valid:2,box:'Inbox',read:false};
let reply,displayUnread=true,label='Unread';
const row={dataset:{key:m.id},classList:{toggle:(_,v)=>displayUnread=v},setAttribute:(name,value)=>{if(name==='aria-label')label=value}};
const messageLabel=message=>message.read?'Read':'Unread';
const ctx={state:{rows:[m],user:'sample'},shown:[m],offline:false,busy:false,syncing:false,queuedBox:null,connected:true,selected:'one',box:'Inbox',key:x=>x.id,refs:x=>x,searchRows:()=>[],clearTimeout,messageLabel,
 render(){displayUnread=!m.read;label=messageLabel(m)},sidebar(){},save:async()=>{},toast(){},fail:assert.fail,$:()=>({}),document:{querySelectorAll:()=>[row],addEventListener(){}},
 api:async op=>op==='batch'?new Promise(r=>reply=r):{},setInterval(){},window:{}};
vm.createContext(ctx);vm.runInContext(source('macOS/ui/actions.js'),ctx);
for(const ok of [false,true]){
 const pending=ctx.performMail([m],'read');
 assert.equal(displayUnread,false);assert.equal(m.read,true);assert.equal(label,'Read');
 ctx.selected='two';reply({results:[{ok}]});await pending;
 assert.equal(m.read,ok);assert.equal(displayUnread,!ok);assert.equal(label,ok?'Read':'Unread');assert.equal(ctx.selected,'two');
}
vm.runInContext(source('desktop/desktop.js'),ctx);
const task=ctx.window.lumenClient.task;
ctx.crypto=require('node:crypto').webcrypto;
await task('task.create',{title:'Follow up',due:'2030-01-01T10:00:00Z'});
const [item]=(await task('task.list')).items;
assert.equal(item.title,'Follow up');await task('task.complete',{id:item.id,completed:true});
assert.equal((await task('task.list')).items[0].completed,true);
ctx.state.user='second';assert.equal((await task('task.list')).items.length,0);
console.log('Read feedback, rollback, selection, timed task, completion and account isolation passed.');
})().catch(e=>{console.error(e);process.exitCode=1});
