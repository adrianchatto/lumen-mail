import {chromium} from 'playwright-core';
import {fileURLToPath} from 'node:url';

const base = new URL('../Previews/',import.meta.url);
const {mkdirSync} = await import('node:fs');
mkdirSync(base,{recursive:true});
const browser = await chromium.launch({channel:'chrome',headless:true});
try {
  for (const [width,height] of [[1440,1000],[390,860],[820,1024],[320,760]]) {
    const page=await browser.newPage({viewport:{width,height},reducedMotion:'reduce'});
    page.on('pageerror',e=>console.log(e));
    page.on('console',message=>{if(message.type()==='error')console.log(message.text())});
    await page.goto(process.env.BUDDHA_URL || new URL('./dist/index.html',import.meta.url).href);
    await page.evaluate(()=>document.fonts.ready);
    const capture = async (name,fullPage=false)=> {
      await page.evaluate(()=>Promise.all([...document.images].map(img=>img.decode())));
      await page.screenshot({path:fileURLToPath(new URL(name+'.png',base)),fullPage});
    };
    await capture('Buddha-Mail-'+width);
    if(width===1440 || width===390) {
      await capture('Buddha-Mail-'+width+'-full',true);
      await page.locator('#scenes button').last().click();
      await page.evaluate(()=>window.scrollTo(0,0));
      await capture('Tea-break-'+width);
      await page.locator('#clear-inbox').click();
      await page.locator('#zero-image').evaluate(el=>el.decode());
      await page.locator('.window').screenshot({path:fileURLToPath(new URL('Inbox-zero-'+width+'.png',base))});
    }
    await page.close();
  }
} finally {await browser.close();}
