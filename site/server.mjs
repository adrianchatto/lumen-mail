import http from 'node:http';
import {createReadStream,lstatSync} from 'node:fs';
import {extname,basename} from 'node:path';
const port=Number(process.env.PORT ?? 8765);
if(!Number.isInteger(port)||port<1||port>65535)throw new Error('Invalid PORT');
const hosts=['127.0.0.1:'+port,'localhost:'+port];
const files=['index.html','main.js','packages.js','style.css','icon.png',
  'stillness.png','tea.png','mist.png','bonsai.png',...['Buddha-Mail-1.5.1.dmg','Buddha-Mail-1.5.1-linux.tar.gz',
  'Buddha-Mail-1.5.1-windows-x64.exe','Buddha-Mail-iPhone-1.3.zip','SHA256SUMS.txt','install.sh'].map(n=>'downloads/'+n)];
const types={'.html':'text/html; charset=utf-8','.css':'text/css','.js':'text/javascript','.png':'image/png','.txt':'text/plain','.gz':'application/gzip','.zip':'application/zip'};
http.createServer((req,res)=>{
 const fail=n=>{res.writeHead(n);res.end()};
 if(!hosts.includes(req.headers.host)||(req.url.startsWith('/downloads/')&&req.headers['sec-fetch-site']==='cross-site'))return fail(403);
 if(!['GET','HEAD'].includes(req.method))return fail(405);
 const name=req.url==='/'?'index.html':req.url.slice(1);
 if(!files.includes(name))return fail(404);
 const file=new URL('dist/'+name,import.meta.url);
 try{
  const stat=lstatSync(file);if(!stat.isFile())return fail(404);
  res.setHeader('Content-Security-Policy',"default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'; form-action 'none'");
  res.setHeader('Referrer-Policy','no-referrer');res.setHeader('X-Content-Type-Options','nosniff');
  res.setHeader('Cross-Origin-Resource-Policy','same-origin');
  if(name.startsWith('downloads/'))res.setHeader('Content-Disposition','attachment; filename="'+basename(name)+'"');
  res.writeHead(200,{'Content-Type':types[extname(name)]||'application/octet-stream','Content-Length':stat.size,'Cache-Control':'no-store'});
  if(req.method==='HEAD')return res.end();
  createReadStream(file).on('error',()=>res.destroy()).pipe(res);
 }catch{return fail(404)}
}).listen(port,'127.0.0.1',()=>console.log('Buddha Mail at http://127.0.0.1:'+port+'/'));
