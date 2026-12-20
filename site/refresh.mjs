// Rebuild the website's availability, size labels and checksum manifest from local packages.
import { mkdirSync, readFileSync, writeFileSync, existsSync, copyFileSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
const here = fileURLToPath(new URL('.',import.meta.url));
const root = join(here,'dist','downloads');
const packages = {
  'Buddha-Mail-1.4.1.dmg':'../macOS/build',
  'Buddha-Mail-1.4.1-linux.tar.gz':'../desktop/build/artifacts',
  'Buddha-Mail-1.4.1-windows-x64.exe':'../desktop/build/artifacts',
  'Buddha-Mail-iPhone-1.2.1.zip':'../iOS/build',
  'install.sh':'..'
};
mkdirSync(root,{recursive:true});
const availability = {};
let manifest = '';
for(const [name,folder] of Object.entries(packages)){
  const source=join(here,folder,name);
  const target=join(root,name);
  if(existsSync(source))copyFileSync(source,target);
  if(!existsSync(target)){console.log('Missing:',name);continue}
  const size=statSync(target).size;
  if(!size)throw new Error('Empty download: '+name);
  const sum=createHash('sha256').update(readFileSync(target)).digest('hex');
  manifest += sum+'  '+name+'\n';
  if(name!=='install.sh')availability[name]=(size/1048576).toFixed(1)+' MB';
}
writeFileSync(join(root,'SHA256SUMS.txt'),manifest);
writeFileSync(join(here,'dist','packages.js'),'window.buddhaPackages = '+JSON.stringify(availability,null,2)+';\n');
console.log(manifest);
