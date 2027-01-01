import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { render } from './build.mjs';
import { files, ipadSourceCommit } from './platforms.mjs';

const content=readFileSync(new URL('content.md',import.meta.url),'utf8');
const page=render(content);

test('Markdown edits reach the HTML without changing a template',()=>{
  const changed=content.replace(/<!-- hero -->\s*# [^\n]+/, '<!-- hero -->\n# A *new* headline')
    .replace('<!-- footer -->','### Can I add another question?\n\nYes, **here**.\n\n<!-- footer -->');
  const html=render(changed);
  assert.match(html,/<h1 id="headline">A <br><em>new<\/em> headline<\/h1>/);
  assert.match(html,/<summary>Can I add another question\?<\/summary><p>Yes, <strong>here<\/strong>\.<\/p>/);
  assert.doesNotMatch(page,/Can I add another question/);
});

test('Every feature, FAQ and platform guide is present in the static file',()=>{
  const group=key=>content.split('<!-- '+key+' -->')[1].split('<!--')[0];
  const count=(str,re)=>[...str.matchAll(re)].length;
  assert.equal(count(page,/class="toolPanel"/g),count(group('features'),/^### /gm));
  assert.equal(count(page,/<h4>/g),count(group('features'),/^#### /gm));
  assert.equal(count(page,/<summary>/g),count(group('faq'),/^### /gm));
  for(const [name,file] of Object.entries(files)){
    assert.ok(page.includes('id="guide-'+name+'" data-file="'+file+'"'));
  }
  assert.ok(page.includes('id="guide-iPad" data-version="iPadOS 17+" data-commit="'+ipadSourceCommit+'"'));
  assert.equal(render(content.replaceAll('\n','\r\n')),page);
  assert.ok(page.includes('href="downloads/install.sh"'));
  assert.ok(!page.includes('{{desktop}}'));
});

test('Missing or duplicated sections block deployment',()=>{
  assert.throws(()=>render(content.replace('<!-- zen -->','')),/section zen/);
  assert.throws(()=>render(content+'\n<!-- hero -->\n# Duplicate'),/Repeated section hero/);
  assert.throws(()=>render(content.replace('<!-- footer -->','<!-- footer -->\n{{typo}}')),/Unresolved placeholder/);
});

test('Raw HTML and active links in editorial text cannot become scripts',()=>{
  const changed=content.replace(
    '<!-- examples -->','<script>doSomething()</script> [Click](javascript:bad)\n\n<!-- examples -->');
  const html=render(changed);
  assert.ok(html.includes('&lt;script&gt;doSomething()&lt;/script&gt;'));
  assert.doesNotMatch(html,/<script>doSomething|href="javascript:/);
});
