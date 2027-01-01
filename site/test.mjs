import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
import { chromium } from 'playwright-core';

import { files as packages } from './platforms.mjs';
const url = process.env.BUDDHA_URL || new URL('./dist/index.html', import.meta.url).href;
const browser = await chromium.launch({ channel: 'chrome', headless: true });
try {
  for (const width of [1440, 820, 390, 320]) {
    const page = await browser.newPage({ viewport: { width, height: 980 }, reducedMotion: 'reduce' });
    page.setDefaultTimeout(5000);
    const fits = async state => assert(
      await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
      `Horizontal overflow at ${width}px (${state})`
    );
    const issues = [];
    page.on('pageerror', error => issues.push(String(error)));
    page.on('response', res => { if (res.status() >= 400) issues.push(res.url()); });
    await page.goto(url);
    await page.evaluate(() => Promise.all([...document.images]
      .filter(image => image.loading !== 'lazy').map(image => image.decode())));
    const menu = page.getByRole('button', {name:'Menu', exact:true});
    if (width <= 760) {
      await menu.click();
      const link = page.getByRole('navigation', {name:'Main'}).getByText('Zen Mode', {exact:true});
      await link.focus();
      await page.keyboard.press('Escape');
      assert.equal(await menu.getAttribute('aria-expanded'),'false');
      assert(await menu.evaluate(element => element === document.activeElement));
      await menu.click();
      await link.click();
      assert.equal(await menu.getAttribute('aria-expanded'),'false');
      assert.equal(new URL(page.url()).hash,'#zen');
    }
    assert.equal(await page.locator('#ipad').count(),1);
    assert.equal(await page.locator('#ipad .ipad-art').getAttribute('role'),'img');
    assert.ok((await page.locator('h1').textContent()).trim());
    const tools=page.locator('.toolTabs [role=tab]');
    const groups=await tools.count();
    assert.ok(groups>0);
    for(let i=0;i<groups;i++){
      await tools.nth(i).click();
      const panel=page.locator('.toolPanel:visible');
      assert.equal(await panel.count(),1);
      assert.equal(await panel.getAttribute('id'),await tools.nth(i).getAttribute('aria-controls'));
      assert.ok(await panel.locator('h4').count());
      await fits('tool group '+i);
    }
    await tools.last().focus();
    await page.keyboard.press('ArrowRight');
    assert.equal(await tools.first().getAttribute('aria-selected'),'true');
    await page.keyboard.press('End');
    assert.equal(await tools.last().getAttribute('aria-selected'),'true');
    await page.keyboard.press('Home');
    const book=page.locator('#manual');
    assert.equal(await book.locator('details').count(),16);
    await book.locator('input').fill('At desk');
    assert.ok(await book.locator('#manual-at-desk').isVisible());
    await book.locator('input').fill('nonsense-no-such-topic');
    assert.equal(await book.locator('details:visible').count(),0);
    await book.locator('input').fill('');
    await book.locator('#bookExpand').click();
    assert.equal(await book.locator('details[open]').count(),16);
    await fits('expanded user manual');
    await book.locator('#bookExpand').click();
    await page.evaluate(()=>{location.hash='manual-at-desk'});
    await page.waitForSelector('#manual-at-desk[open] .chapterText');
    for(const [device,w] of [['iPhone',1206],['Desktop',1440]]){
      await book.locator('#manual-at-desk .guideSwitch').getByText(device,{exact:true}).click();
      await page.waitForFunction(width=>document.querySelector('#manual-at-desk canvas')?.width===width,w);
    }
    await book.locator('#manual-at-desk summary').click();
    await page.evaluate(()=>{location.hash='top'});
    const faq=page.locator('#help details');
    assert.ok(await faq.count());
    for(const item of await faq.all()){
      await item.locator('summary').click();
      assert.ok(await item.locator('p').first().isVisible());
      await fits('expanded answer');
      await item.locator('summary').click();
    }
    for (const button of await page.locator('#messages button').all()) {
      await button.click();
      const attachment = await page.locator('#reader img').evaluate(async image => { await image.decode(); return image.src; });
      assert.match(attachment, /\/mist\.png$/);
    }
    await page.locator('#search-toggle').click();
    await page.locator('#search').fill('nothing-in-this-demo');
    assert.equal(await page.locator('#zero').isVisible(), false);
    await page.locator('#search-toggle').click();
    await page.locator('[data-action="snooze"]').click();
    await page.locator('[data-box="Snoozed"]').first().click();
    await page.locator('[data-action="restore"]').click();
    await page.locator('[data-box="Inbox"]').first().click();
    assert.equal(await page.locator('#messages button').count(),4);
    await fits('initial');
    const missing = await page.locator('a[href^="#"]').evaluateAll(links => links
      .map(link => link.hash).filter(hash => !document.getElementById(decodeURIComponent(hash.slice(1)))));
    assert.deepEqual(missing, [], 'Missing internal anchors');

    await page.locator('#clear-inbox').click();
    const scenes = page.locator('#scenes button');
    assert.equal(await scenes.count(), 2);
    for (const [i, file] of ['stillness.png', 'tea.png'].entries()) {
      await scenes.nth(i).click();
      assert.equal(await scenes.nth(i).getAttribute('aria-pressed'), 'true');
      assert.equal(await scenes.nth(1 - i).getAttribute('aria-pressed'), 'false');
      const src = await page.locator('img#zero-image').evaluate(async img => {
        await img.decode();
        return new URL(img.currentSrc).pathname;
      });
      assert(src.endsWith('/' + file), src);
      await fits(file);
    }

    await page.locator('#reset-inbox').click();
    assert.equal(await page.locator('[data-zen=done]').isVisible(),true);
    const count = await page.locator('#zenMessages').evaluate(t=>t.content.childElementCount);
    for(let i=0;i<count;i++){
      const action=['todo','later','done'][i%3];
      await page.locator('[data-zen='+action+']').click();
    }
    assert.match(await page.locator('#zenExample').innerText(),/Session complete/);
    await page.locator('#zenExample img').evaluate(image=>image.decode());
    await page.locator('[data-zen=reset]').click();
    await fits('Zen demo');
    const preview = page.locator('#preview');
    const files = page.locator('#folders [data-box="Files"]');
    const fileCount = () => files.locator('span').textContent();
    const messagePins = page.locator('#folders [data-box="Pinned"] span');
    const dialog = page.getByRole('dialog');
    const opener = page.locator('#reader [data-file]');
    const pin = page.locator('#reader [data-file-pin]');
    const pinned = page.locator('#file-grid [data-file]');
    await files.click();
    await page.getByText('No files pinned yet').waitFor();
    await page.getByText('Browse sample messages').click();
    await opener.click();
    await dialog.waitFor();
    const file = await dialog.locator('img').evaluate(async img => { await img.decode(); return img.src; });
    assert.equal(file, await page.locator('#reader img').evaluate(img => img.src));
    assert(await dialog.evaluate(d => d.matches(':modal') && d.scrollWidth <= d.clientWidth));
    await fits('attachment dialog');
    await dialog.getByText('Pin to Files').click();
    await page.keyboard.press('Escape');
    await dialog.waitFor({state:'hidden'});
    await page.waitForFunction(() => document.activeElement.matches('#reader [data-file]'));
    assert.equal(await fileCount(),'1');
    assert.equal(await messagePins.textContent(),'1');
    assert.equal(await pin.getAttribute('aria-pressed'),'true');
    await pin.click();
    assert.equal(await fileCount(),'0');
    await pin.click();
    await page.locator('#reader [data-action="pin"]').click();
    assert.equal(await messagePins.textContent(),'2');
    assert.equal(await fileCount(),'1');
    await preview.locator('#clear-inbox').click();
    await preview.locator('#zero').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#zero-image').getAttribute('src'),'tea.png');
    await page.locator('#zero [data-scene="0"]').click();
    assert.equal(await page.locator('#zero-image').getAttribute('src'),'stillness.png');
    await fits('Inbox Zero');
    await files.click();
    assert.equal(await pinned.count(),1);
    await fits('Files');
    await pinned.click();
    await dialog.waitFor();
    assert.equal(await dialog.locator('img').evaluate(img => img.src), file);
    await dialog.getByRole('button',{name:'Close preview'}).click();
    await dialog.waitFor({state:'hidden'});
    await page.waitForFunction(() => document.activeElement.matches('#file-grid [data-file]'));
    await page.locator('#file-grid [data-file-pin]').click();
    await page.getByText('No files pinned yet').waitFor();
    assert.equal(await messagePins.textContent(),'2');
    assert.equal(await fileCount(),'0');
    await page.locator('#folders [data-box="Inbox"]').click();
    assert.equal(await page.locator('#zero').isVisible(),true);
    await preview.locator('#reset-inbox').click();
    await preview.locator('#messages').waitFor({ state: 'visible' });
    await fits('reset');

    const downloadBase = await page.evaluate(() => window.buddhaDownloadBase || 'downloads/');
    const platforms = page.locator('#platforms button');
    assert.deepEqual((await platforms.allInnerTexts()).map(s => s.trim()), [...Object.keys(packages),'iPad']);
    for (const [i, [name, file]] of Object.entries(packages).entries()) {
      await platforms.nth(i).click();
      assert.equal(await page.locator('#product').innerText(), 'Buddha Mail for ' + name);
      assert.ok(await page.locator('#how li').count(), 'Missing instructions for ' + name);
      assert.equal(await page.locator('#download').getAttribute('aria-disabled'),null);
      const href = await page.locator('#download').getAttribute('href');
      assert.equal(new URL(href, url).href, new URL(downloadBase + file, url).href);
      assert.equal(await page.locator('#current-source').getAttribute('href'),
        'https://github.com/adrianchatto/lumen-mail/archive/393ebefe3b33397017e3ae640c20c4d1e2dfafbd.zip');
      await fits(name);
      if(width===1440 && url.startsWith('http') && downloadBase === 'downloads/') {
        const [download] = await Promise.all([page.waitForEvent('download'),page.locator('#download').click()]);
        const hash=createHash('sha256').update(readFileSync(await download.path())).digest('hex');
        assert.equal(download.suggestedFilename(),file);
        assert(readFileSync(new URL('./dist/downloads/SHA256SUMS.txt',import.meta.url),'utf8').includes(hash+'  '+file));
      }
    }
    await platforms.getByText('iPad',{exact:true}).click();
    assert.equal(await page.locator('#product').innerText(),'Buddha Mail for iPad');
    assert.equal(await page.locator('#version').innerText(),'iPadOS 17+ · Xcode source');
    assert.equal(await page.locator('#download').innerText(),'Download the source ZIP');
    assert.equal(await page.locator('#download').getAttribute('href'),'https://github.com/adrianchatto/lumen-mail/archive/393ebefe3b33397017e3ae640c20c4d1e2dfafbd.zip');
    assert.equal(await page.locator('#download').getAttribute('aria-disabled'),null);
    assert.equal(await page.locator('#sums').isVisible(),false);
    assert.equal(await page.locator('#current-source').isVisible(),false);
    assert.match(await page.locator('#how').innerText(),/available as a source preview/i);
    assert.match(await page.locator('#how').innerText(),/BuddhaMail.xcodeproj/);
    await fits('iPad source preview');

    if(width===1440) {
      const ipadPage=await browser.newPage({viewport:{width:1024,height:850},userAgent:'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15'});
      await ipadPage.addInitScript(()=>Object.defineProperty(navigator,'maxTouchPoints',{get:()=>5}));
      await ipadPage.goto(url);
      assert.equal(await ipadPage.locator('#platforms button[aria-pressed=true]').innerText(),'iPad');
      await ipadPage.close();
    }

    assert.deepEqual(issues,[]);
    await page.close();
    console.log(`${width}px OK`);
  }
} finally {
  await browser.close();
}
