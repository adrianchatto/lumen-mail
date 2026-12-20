import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import mirror from './_worker.js';

const routes=JSON.parse(readFileSync(new URL('_routes.json',import.meta.url),'utf8'));
const request=(path,options={})=>new Request('https://buddhamail.chattoweb.com'+path,options);
const assets={ASSETS:{fetch:async req=>new Response('backup '+new URL(req.url).pathname,{headers:{'Content-Type':'text/html'}})}};

test('Public routes fetch only the corresponding GitHub file without viewer credentials', async t=>{
  const upstream=t.mock.method(globalThis,'fetch',async url=>{
    const type=url.endsWith('.js')?'application/javascript':url.endsWith('.png')?'image/png':url.endsWith('.css')?'text/css':'text/html';
    return new Response('live',{headers:{'Content-Type':type,'Set-Cookie':'ignored=1'}});
  });
  for(const path of routes.include){
    const result=await mirror.fetch(request(path+'?private=value',{headers:{cookie:'demo=1',authorization:'example'}}),assets);
    const [url,options]=upstream.mock.calls.at(-1).arguments;
    assert.equal(url,'https://adrianchatto.github.io/lumen-mail/'+(path==='/index.html'?'':path.slice(1)));
    assert.equal(options.headers,undefined);
    assert.equal(options.redirect,'manual');
    assert.equal(await result.text(),'live');
    assert.equal(result.headers.get('x-buddha-source'),'github-pages');
    assert.equal(result.headers.has('set-cookie'),false);
    assert.match(result.headers.get('content-security-policy'),/frame-ancestors 'none'/);
  }
  const head=await mirror.fetch(request('/',{method:'HEAD'}),assets);
  assert.equal(head.body,null);
  const before=upstream.mock.callCount();
  assert.equal((await mirror.fetch(request('/',{method:'POST'}),assets)).status,405);
  await mirror.fetch(request('/other'),assets);
  assert.equal(upstream.mock.callCount(),before);
});

test('Timeouts, redirects, error pages and unexpected content types use the local copy', async t=>{
  const upstream=t.mock.method(globalThis,'fetch',async ()=>{throw Error('offline')});
  const check=async ()=>{
    const result=await mirror.fetch(request('/index.html'),assets);
    assert.equal(result.headers.get('x-buddha-source'),'snapshot');
    assert.equal(await result.text(),'backup /');
  };
  await check();
  for(const status of [301,404,503,200]){
    upstream.mock.mockImplementation(async ()=>new Response('unexpected',{status,headers:{'content-type':'text/plain'}}));
    await check();
  }
});
