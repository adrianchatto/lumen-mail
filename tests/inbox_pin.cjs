const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const src=file=>fs.readFileSync(path.join(__dirname,'../macOS/ui',file),'utf8');
const app=src('app.js'),slice=(a,b)=>app.slice(app.indexOf(a),app.indexOf(b,app.indexOf(a)));
let finish;
let m={box:'Inbox',mid:'<sample@example.org>',fromAddr:'sender@example.org',uid:1,valid:2,id:'sample',flagged:false,read:false};
const ctx={toast:()=>{},fail:assert.fail,state:{rows:[m],pins:{},pages:{},snooze:{}},busy:false,offline:false,connected:true,queuedBox:null,syncing:false,filter:'All',selected:'',box:'Inbox',shown:[m],refs:x=>x,clearTimeout,api:async op=>op==='batch'?new Promise(r=>finish=r):{ok:true},searchRows:()=>[],render(){},sidebar(){},save:async()=>{},searchSession:()=>null,domainGate:{ingest(){}},updateGoal(){},inboxTotal:0,isReviewView:()=>false,searchScope:()=>true,$:()=>({}),document:{querySelectorAll:()=>[]},window:{}};
vm.createContext(ctx);vm.runInContext(src('actions.js')+'\n'+slice('const key=m=>','const snoozeWake')+app.match(/const merge=.*;/)[0]+'\n'+slice('function chooseRows()', 'function displayName(')+slice('function integrate(', 'async function sync('),ctx);
(async()=>{
const read=ctx.performMail([m],'read');
await ctx.performMail([m],'pin');ctx.box='Pins';
assert.equal(ctx.chooseRows().length,1);
finish({results:[{ok:true}]});await read;
for(const uid of [1,2,2]){
 ctx.integrate('Inbox',{rows:[{...m,uid,flagged:false}],valid:2,more:false});
 assert.equal(ctx.chooseRows().length,1);
}
ctx.integrate('Inbox',{rows:[{...m,uid:2,id:'parsed-again',flagged:false}],valid:2,more:false});
assert.equal(ctx.chooseRows().length,1);
await ctx.performMail(ctx.chooseRows(),'pin');assert.equal(ctx.chooseRows().length,0);
console.log('Inbox pin during read, ordinary refresh, UID replacement and unpin passed');
})().catch(e=>{console.error(e);process.exitCode=1});
