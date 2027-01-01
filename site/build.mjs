import { readdirSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import MarkdownIt from 'markdown-it';
import { desktop, iphone, iphoneBuild, sourceURL, files } from './platforms.mjs';

const read = name => readFileSync(new URL(name, import.meta.url), 'utf8');
const md = new MarkdownIt({ html: false, linkify: false }).disable(['image']);
md.validateLink = href => /^https:\/\/[^/]/.test(href) || /^#[\w-]+$/.test(href) || href === 'downloads/install.sh';
const escape = md.utils.escapeHtml;
// The mark matches the lotus path in Brand/icon.svg.
const mark = '<svg class="mark" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="#b95324" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20c-5.7 0-9.7-2.9-10-8 4.6-.2 8 2.4 10 8zm0 0c5.7 0 9.7-2.9 10-8-4.6-.2-8 2.4-10 8zm0 0C7.5 16 7 10.5 12 5c5 5.5 4.5 11 0 15z"/></svg>';
const requireText = (value, description) => {
  if (!value?.trim()) throw new Error('Missing ' + description + ' in site/content.md');
  return value.trim();
};

// Use the parser's heading positions so Markdown examples in code fences stay intact.
function parts(source, level, section) {
  const lines = source.split('\n');
  const tokens = md.parse(source, {});
  const starts = tokens.flatMap((token,i) => token.type === 'heading_open' && token.tag === 'h'+level
    ? [{ title: tokens[i+1].content, start: token.map[0], end: token.map[1] }] : []);
  if (!starts.length) throw new Error('Expected a level ' + level + ' heading in ' + section);
  return {
    intro: lines.slice(0,starts[0].start).join('\n').trim(),
    items: starts.map(({title,end},i) => ({
      title: requireText(title,section+' heading'),
      body: requireText(lines.slice(end,starts[i+1]?.start).join('\n'),section+' text under '+title)
    }))
  };
}

function heading(text,level,id) {
  const html = md.render(text);
  if (!html.startsWith('<h'+level+'>')) throw new Error('Expected a heading for '+id);
  return html.replace('<h'+level+'>','<h'+level+' id="'+id+'">');
}

function columns(items, icons, level) {
  return '<div class="columns">'+items.map(({title,body},i) =>
    '<div><span data-icon="'+icons[i%icons.length]+'"></span><h'+level+'>'+
      md.renderInline(title)+'</h'+level+'>'+md.render(body)+'</div>'
  ).join('\n')+'</div>';
}

export function render(source, template = read('template.html')) {
  const blocks = new Map();
  if (source.includes('sha256sum -c -') && !source.includes('file='+files.Linux)) throw Error('Refresh Linux install command and digest for this release');
  const chunks = source.replace(/\r\n?/g,'\n').replaceAll('{{desktop}}',desktop)
    .split(/^<!-- ([a-z-]+) -->[ \t]*$/m);
  if (chunks[0].replace(/<!--[^]*?-->/g,'').trim()) throw new Error('Unexpected text before the first section');
  for (let i=1; i<chunks.length; i+=2) {
    const name=chunks[i];
    if (blocks.has(name)) throw new Error('Repeated section '+name);
    blocks.set(name,chunks[i+1].trim());
  }
  function take(name) {
    const value = requireText(blocks.get(name),'section '+name);
    blocks.delete(name);
    return value;
  }
  const plain = name => escape(take(name));
  const tools = parts(take('features'),3,'features');
  const everyday = parts(take('everyday'),3,'everyday');
  const faq = parts(take('faq'),3,'faq');
  const examples = parts(take('examples'),3,'examples');
  const icons = [
    ['pin','inbox','clock'], ['tea','review','lotus'],
    ['check','clock','steps'], ['desk','draft','cloud']
  ];
  const chapters=parts(read('manual.md').trim(),2,'manual').items;
  const ids=['install','inbox','senders','pins','at-desk','archive','search','compose','files','snooze','my-day','focus','tasks','shortcuts','sync','troubleshooting'];
  if(chapters.length!==ids.length)throw Error('Every manual chapter needs a stable link');
  const values = {
    mark, sourceURL,
    manualVersions:'This guide covers the current source, including the iPad preview. Some controls differ in the packaged releases.',
    manual:chapters.map(({title,body},i)=>{
      const id='manual-'+ids[i];
      return '<details id="'+id+'"><summary class="chapter">'+escape(title)+'</summary>'+
        '<div class="chapterText">'+md.render(body)+'<div class="chapterLinks"><a href="#'+id+'">Link to this chapter</a><a href="#manual">Back to topics ↑</a></div></div></details>';
    }).join('\n'),
    title: plain('title'), description: plain('description'), label: plain('label'),
    hero: heading(take('hero'),1,'headline'),
    primary: plain('primary'), secondary: plain('secondary'),
    hint: md.renderInline(take('preview-hint')),
    zen: heading(take('zen'),2,'zenHeading'),
    examples: examples.items.map(({title,body}) => {
      const fields = body.split(/\n\s*\n/);
      if (fields.length !== 2) throw new Error('Use a subject and a message for '+title);
      return '<article><h3>'+escape(title)+'</h3>'+fields.map(value=>'<p>'+escape(value)+'</p>').join('')+'</article>';
    }).join('\n'),
    toolIntro: heading(tools.intro,2,'toolsHeading'),
    tabs: tools.items.map(({title},i) => '<button type="button" role="tab" id="tool-tab-'+i+
      '" aria-controls="tool-panel-'+i+'">'+escape(title)+'</button>').join('\n'),
    panels: tools.items.map(({title,body},i) => {
      const group = parts(body,4,title);
      if (group.intro) throw new Error('Put each tool in '+title+' under a #### heading');
      return '<section class="toolPanel" id="tool-panel-'+i+'"><h3>'+escape(title)+'</h3>'+
        columns(group.items, icons[i%icons.length],4)+'</section>';
    }).join('\n'),
    everyday: heading(everyday.intro,2,'less')+columns(everyday.items,['review','files','lotus'],3),
    downloads: heading(take('downloads'),2,'get'),
    guides: Object.entries(files).map(([platform,file]) => {
      const version = platform === 'iPhone' ? `${iphone} (build ${iphoneBuild})` : desktop;
      return '<template id="guide-'+platform+'" data-file="'+file+'" data-version="'+version+'">'+
        md.render(take(platform.toLowerCase()))+'</template>';
    }).join('\n')+'\n<template id="guide-iPad" data-version="iPadOS 17+" data-source="'+sourceURL+'">'+md.render(take('ipad'))+'</template>',
    faq: heading(faq.intro,2,'questions')+faq.items.map(({title,body}) =>
      '<details><summary>'+md.renderInline(title)+'</summary>'+md.render(body)+'</details>').join('\n'),
    footer: plain('footer')
  };
  if (blocks.size) throw new Error('Unknown sections in content.md: '+[...blocks.keys()].join(', '));
  const html=template.replace(/{{(\w+)}}/g,(_,key)=>requireText(values[key],key));
  if (/{{\w+}}/.test(html)) throw new Error('Unresolved placeholder in website');
  return html.replace('<!doctype html>', '<!doctype html>\n<!-- Generated from site/content.md. Edit Markdown on main to publish. -->');
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href===import.meta.url) {
  const guide=new URL('guide/',import.meta.url);
  const screens=readdirSync(guide).filter(name=>/^[a-zA-Z-]+[.]webp$/.test(name)).sort().map(name=>{
    const bytes=readFileSync(new URL(name,guide)).toString('base64');
    return '<template id="screen-'+name.slice(0,-5)+'">'+bytes+'</template>';
  });
  const riverside=readFileSync(new URL('art/riverside.webp',import.meta.url)).toString('base64');
  screens.push('<template id="art-riverside">'+riverside+'</template>');
  const page=render(read('content.md')).replace('</body>',screens.join('\n')+'</body>');
  mkdirSync(new URL('dist/',import.meta.url),{recursive:true});
  writeFileSync(new URL('dist/index.html',import.meta.url),page);
  console.log('Built site/dist/index.html from site/content.md');
}
