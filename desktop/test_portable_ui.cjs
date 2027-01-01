'use strict';

const assert=require('node:assert/strict');
const {execFileSync}=require('node:child_process');
const {mkdtempSync,rmSync}=require('node:fs');
const {tmpdir}=require('node:os');
const {join,resolve}=require('node:path');
const {pathToFileURL}=require('node:url');
const {test}=require('node:test');

const chrome=process.env.BUDDHA_TEST_BROWSER;
const playwright=process.env.BUDDHA_TEST_PLAYWRIGHT;

function bridgeFixture(platform){
 const user='sam@icloud.com';
 const message={id:'test-1',uid:1,valid:'fixture',box:'Inbox',name:'Cam Lee',date:Date.now(),
  subject:'Fixture message',fromAddr:'cam@example.test',to:[user],cc:[],body:'Example only.',read:true,files:[],links:[]};
 const page={rows:[message],matched:1,more:false,valid:'fixture'};
 window.fixture={requests:[],picks:0,finishedPicks:0};
 function receive(packet){
  const {id,request}=JSON.parse(packet);
  window.fixture.requests.push(request);
  let result=true;
  switch(request.action){
   case 'boot':result=platform==='gtk'?{connected:false,user,usernameMode:'short'}:{connected:false};break;
   case 'connect':
    if(request.password==='abcd-efgh-ijkl-mnop')result={connectionFailure:'auth-rejected',phase:'login',message:'Rejected'};
    else if(request.password==='aaaa-bbbb-cccc-dddd')result={connectionFailure:'password-expired',phase:'login',message:'Expired'};
    else result={user,usernameMode:request.usernameMode,page};
    break;
   case 'page':result=page;break;
   case 'domainSync':result={records:[]};break;
   case 'attach':result=++window.fixture.picks===1?[]:[{id:'fixture-attachment',name:'outline.txt'}];break;
  }
  setTimeout(()=>{
   if(platform==='gtk')window.lumenReply({id,result});
   else window.fixture.deliver({data:{id,result}});
   if(request.action==='attach')window.fixture.finishedPicks++;
  },15);
 }
 if(platform==='gtk')window.webkit={messageHandlers:{lumen:{postMessage:receive}}};
 else window.chrome={webview:{postMessage:receive,addEventListener:(_event,fn)=>{window.fixture.deliver=fn}}};
}

const focused=(page,locator)=>page.waitForFunction(selector=>document.activeElement.matches(selector),locator);

async function assertLayout(page,container,controls){
 const failures=await page.locator(container).evaluate((root,selectors)=>{
  const problems=[];
  const bounds=root.getBoundingClientRect();
  if(root.scrollWidth>root.clientWidth+1)problems.push('dialog overflows horizontally');
  if(bounds.left<0||bounds.right>innerWidth||bounds.top<0||bounds.bottom>innerHeight)problems.push('dialog exceeds viewport');
  for(const selector of selectors){
   const element=root.querySelector(selector),rect=element?.getBoundingClientRect();
   if(!rect||!rect.height||rect.left<bounds.left-1||rect.right>bounds.right+1||rect.top<bounds.top-1||rect.bottom>bounds.bottom+1){
    problems.push(selector+' is clipped');continue;
   }
   if(element.scrollWidth>element.clientWidth+1)problems.push(selector+' overflows horizontally');
   const top=document.elementFromPoint((rect.left+rect.right)/2,(rect.top+rect.bottom)/2);
   if(!element.contains(top))problems.push(selector+' is obscured');
  }
  return problems;
 },controls);
 assert.deepEqual(failures,[]);
}

test('portable first run and attachment hand-off',
 {skip:!chrome||!playwright?'Set BUDDHA_TEST_BROWSER and BUDDHA_TEST_PLAYWRIGHT to run browser checks':false},async t=>{
  const build=mkdtempSync(join(tmpdir(),'buddha-portable-ui-'));
  t.after(()=>rmSync(build,{recursive:true,force:true}));
  execFileSync('python3',['-c','from pathlib import Path; from desktop.build import shared; import sys; shared(Path(sys.argv[1]))',build],{
   cwd:resolve(__dirname,'..'),env:{...process.env,BUDDHA_MAIL_BUILD:join(build,'output')}
  });
  const browser=await require(playwright).chromium.launch({headless:true,executablePath:chrome,args:['--no-sandbox']});
  t.after(()=>browser.close());
  await t.test('sample and sign-in fit wide, tiled, and scaled content areas',async()=>{
   const page=await browser.newPage();
   try{
    await page.addInitScript(bridgeFixture,'windows');
    for(const [width,height,textSize] of [[1024,768,16],[760,520,16],[608,416,20]]){
     await page.setViewportSize({width,height});
     await page.goto(pathToFileURL(join(build,'ui/index.html')).href);
     await page.evaluate(size=>{document.documentElement.style.fontSize=size+'px'},textSize);
     const sample=page.locator('[data-do=sampleInbox]');
     await sample.waitFor();
     await assertLayout(page,'#overlay .dialog',['[data-do=login]','[data-do=sampleInbox]']);
     await sample.press('Enter');
     await page.getByRole('heading',{name:'A table for Saturday'}).waitFor();
     await assertLayout(page,'#overlay .dialog',['.sample-header','.sample-header [data-do=close]','.sample-actions','[data-sample=reply]','[data-sample=move]']);
     await page.keyboard.press('Escape');
     await focused(page,'[data-do=sampleInbox]');
     await page.locator('[data-do=login]').click();
     const login=page.locator('.portable-login[open]');
     await login.waitFor();
     await assertLayout(page,'.portable-login',['[name=address]','[name=pass]','.login-username summary','#login-cancel','[type=submit]']);
     await login.locator('.login-steps summary').press('Space');
     await login.getByRole('button',{name:'Open Apple Account'}).waitFor();
     await assertLayout(page,'.portable-login',['#login-cancel','[type=submit]']);
     await page.keyboard.press('Escape');
     await sample.waitFor();
    }
   }finally{await page.close()}
  });
  for(const platform of ['windows','gtk']){
   await t.test(platform,async()=>{
    const width=platform==='windows'?760:570;
    const page=await browser.newPage({viewport:{width,height:520}});
    page.setDefaultTimeout(10000);
    try{
     const errors=[],network=[];
     page.on('pageerror',error=>errors.push(error.message));
     await page.route(/^https?:/,route=>{network.push(route.request().url());return route.abort()});
     await page.addInitScript(bridgeFixture,platform);
     await page.goto(pathToFileURL(join(build,'ui/index.html')).href);
     const setup=page.getByRole('dialog',{name:'Connect iCloud Mail',exact:true});
     const launchSample=setup.getByRole('button',{name:'Try a sample inbox'});
     await setup.waitFor();
     if(platform==='windows'){
      await page.waitForFunction(()=>window.fixture.requests.some(request=>request.action==='checkReady'));
      const before=await page.evaluate(()=>window.fixture.requests.length);
      await launchSample.click();
      const sample=page.getByRole('dialog',{name:'Sample inbox',exact:true});
      await sample.getByRole('heading',{name:'A table for Saturday'}).waitFor();
      await sample.getByRole('button',{name:'Archive',exact:true}).last().click();
      await sample.getByRole('status').filter({hasText:'Sample message archived.'}).waitFor();
      await sample.getByRole('button',{name:'Undo',exact:true}).click();
      await sample.getByRole('button',{name:'Reply',exact:true}).click();
      await sample.getByRole('textbox',{name:'Message'}).fill('Practice only');
      await page.keyboard.press('Control+f');
      await sample.getByRole('button',{name:'Keep sample reply'}).click();
      assert.equal(await sample.getByRole('button',{name:'Send',exact:true}).count(),0);
      assert.equal(await page.evaluate(()=>window.fixture.requests.length),before);
      await sample.getByRole('button',{name:'Exit preview'}).click();
      await focused(page,'[data-do=sampleInbox]');
      await launchSample.click();
      await sample.getByRole('button',{name:'Reply',exact:true}).click();
      assert.equal(await sample.getByRole('textbox',{name:'Message'}).inputValue(),'');
      await page.keyboard.press('Escape');
      await setup.waitFor();
     }else assert.equal(await launchSample.count(),0);

     await setup.getByRole('button',{name:'Enter app-specific password'}).click();
     const credentials=page.locator('dialog.portable-login');
     const address=credentials.getByLabel('iCloud Mail address'),password=credentials.getByLabel('App-specific password',{exact:true});
     const connect=credentials.getByRole('button',{name:'Connect',exact:true});
     if(platform==='windows'){
      await connect.click();
      await credentials.getByRole('alert').filter({hasText:'primary iCloud Mail address'}).waitFor();
      await focused(page,'input[name=address]');
      await address.fill('sam@icloud.com');
     }else{
      assert.equal(await address.inputValue(),'sam@icloud.com');
      assert.equal(await address.getAttribute('readonly'),'');
     }
     await credentials.locator('.login-steps summary').click();
     await credentials.getByRole('button',{name:'Open Apple Account'}).click();
     await page.waitForFunction(()=>window.fixture.requests.some(request=>request.action==='accountLink'&&request.apple));
     await connect.click();
     await credentials.getByRole('alert').filter({hasText:'16-character'}).waitFor();
     await focused(page,'input[name=pass]');
     assert.equal(await page.evaluate(()=>window.fixture.requests.filter(request=>request.action==='connect').length),0);
     await password.fill('abcd-efgh-ijkl-mnop');
     await connect.click();
     await credentials.getByRole('alert').filter({hasText:'iCloud rejected that sign-in'}).waitFor();
     await focused(page,'input[name=pass]');
     assert.equal(await address.inputValue(),'sam@icloud.com');
     const mode=credentials.getByLabel('Sign in using');
     assert.equal(await mode.inputValue(),platform==='gtk'?'short':'full');
     await mode.selectOption('short');
     await password.fill('aaaa-bbbb-cccc-dddd');
     await connect.click();
     await credentials.getByRole('alert').filter({hasText:'this password expired'}).waitFor();
     await focused(page,'input[name=pass]');
     assert.equal(await password.inputValue(),'');
     await password.fill('qrst-uvwx-yzab-cdef');
     await connect.click();
     const row=page.getByRole('button',{name:/Cam Lee, Fixture message/});
     await row.waitFor();
     await row.click();
     await page.getByRole('button',{name:'Reply',exact:true}).click();
     const body=page.locator('#body'),attach=page.locator('[data-do=attach]');
     await body.fill('Keep my text');
     await body.press('Control+a');
     assert.equal(await body.evaluate(el=>el.selectionEnd-el.selectionStart),12);
     await body.press('Control+n');
     assert.equal(await body.inputValue(),'Keep my text');
     await attach.click();
     await page.waitForFunction(()=>window.fixture.finishedPicks===1);
     await focused(page,'[data-do=attach]');
     assert.equal(await page.locator('#included button').count(),0);
     await attach.press('Enter');
     await page.getByRole('button',{name:'outline.txt'}).waitFor();
     await focused(page,'[data-do=attach]');
     assert.equal(await body.inputValue(),'Keep my text');
     await page.keyboard.press('Escape');
     await page.getByRole('heading',{name:'Fixture message',exact:true}).waitFor();
     assert.deepEqual(errors,[]);
     assert.deepEqual(network,[]);
    }finally{await page.close()}
   });
  }
 });
