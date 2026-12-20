import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
import { chromium } from 'playwright-core';

const url = process.env.BUDDHA_URL || new URL('./dist/index.html', import.meta.url).href;
const packages = {
  Mac: 'Buddha-Mail-1.5.0.dmg',
  Windows: 'Buddha-Mail-1.5.0-windows-x64.exe',
  Linux: 'Buddha-Mail-1.5.0-linux.tar.gz',
  iPhone: 'Buddha-Mail-iPhone-1.3.zip',
};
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
    await page.evaluate(() => Promise.all(Array.from(document.images, image => image.decode())));
    assert.equal(await page.locator('h1').textContent(), 'Inbox zero. Inner peace.');
    for (const button of await page.locator('#messages button').all()) {
      await button.click();
      const attachment = await page.locator('#reader img').evaluate(async image => { await image.decode(); return image.src; });
      assert.match(attachment, /\/(stillness|tea)\.png$/);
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

    const scenes = page.locator('#scenes button');
    assert.equal(await scenes.count(), 2);
    for (const [i, file] of ['stillness.png', 'tea.png'].entries()) {
      await scenes.nth(i).click();
      assert.equal(await scenes.nth(i).getAttribute('aria-pressed'), 'true');
      assert.equal(await scenes.nth(1 - i).getAttribute('aria-pressed'), 'false');
      const src = await page.locator('img#scene').evaluate(async img => {
        await img.decode();
        return new URL(img.currentSrc).pathname;
      });
      assert(src.endsWith('/' + file), src);
      await fits(file);
    }

    assert.equal(await page.locator('[data-zen=done]').isVisible(),true);
    for (const action of ['todo','later','done']) await page.locator('[data-zen='+action+']').click();
    assert.match(await page.locator('#zenExample').innerText(),/1 done · 1 for later · 1 to do/);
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
    assert.deepEqual((await platforms.allInnerTexts()).map(s => s.trim()), Object.keys(packages));
    for (const [i, [name, file]] of Object.entries(packages).entries()) {
      await platforms.nth(i).click();
      assert.equal(await page.locator('#product').innerText(), 'Buddha Mail for ' + name);
      const href = await page.locator('#download').getAttribute('href');
      assert.equal(new URL(href, url).href, new URL(downloadBase + file, url).href);
      await fits(name);
      if(width===1440 && url.startsWith('http') && downloadBase === 'downloads/') {
        const [download] = await Promise.all([page.waitForEvent('download'),page.locator('#download').click()]);
        const hash=createHash('sha256').update(readFileSync(await download.path())).digest('hex');
        assert.equal(download.suggestedFilename(),file);
        assert(readFileSync(new URL('./dist/downloads/SHA256SUMS.txt',import.meta.url),'utf8').includes(hash+'  '+file));
      }
    }
    assert.deepEqual(issues,[]);
    await page.close();
    console.log(`${width}px OK`);
  }
} finally {
  await browser.close();
}
