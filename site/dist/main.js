'use strict';
const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const paths = {
  desk: 'M3 4h18v13H3zM12 17v4m-5 0h10',
  draft: 'M14 5l5 5M4 20l4-1L21 6l-4-4L4 15zM13 20h8',
  steps: 'M3 19h6v-5h6V9h6V4',
  download: 'M12 3v12m-5-5 5 5 5-5M4 15v4q0 2 2 2h12q2 0 2-2v-4',
  arrow: 'M3 12h17m-6-6 6 6-6 6',
  reset: 'M3 10a9 9 0 1 1 1 7M3 4v6h6',
  lotus: 'M12 20C6 15 7 8 12 3c5 5 6 12 0 17Zm0 0C6 20 3 15 3 8l5 2m8 0 5-2c0 7-3 12-9 12Zm-6 1h12',
  tea: 'M3 10h14v3a7 7 0 0 1-14 0ZM17 11h2a3 3 0 1 1-1 6h-2M3 21h15M6 3c-2 2 2 2 0 4m5-5c-2 2 2 3 0 5',
  menu: 'M3 7h18M3 17h18', cloud: 'M6 19a5 5 0 0 1-.7-10A7 7 0 0 1 19 10a4.5 4.5 0 0 1-1 9Z',
  inbox: 'M3 13h5l2 3h4l2-3h5M3 13l3-8h12l3 8v6H3Z',
  files: 'M3 7V5q0-1 1-1h5l2 3h9q1 0 1 1v11q0 1-1 1H4q-1 0-1-1ZM3 10h18',
  close: 'M6 6l12 12M6 18 18 6',
  pin: 'm15 3 6 6-3 1-4 5-1 4-8-8 4-1 5-4zM9 15l-6 6',
  clock: 'M12 7v5l4 2 M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0',
  archive: 'M3 4h18v4H3Z M5 8v12h14V8 M10 12h4',
  review:'M21 12v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6q0-2 2-2h9M3 6l9 7 3-2.5M16 6l2 2 4-5',
  search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0M16 16l5 5',
  check:'M4 12l5 5L20 6', restore:'M10 5l-7 6 7 6v-4q8-1 11 5 0-10-11-10z'
};
const icon = name => '<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" stroke-linecap="round"><path d="'+paths[name]+'"/></svg>';
all('[data-icon]').forEach(el => { el.innerHTML = icon(el.dataset.icon); });

// All panels are readable before JavaScript and with scripts turned off.
const toolTabs = all('.toolTabs [role="tab"]');
function selectTool(index, focus=false) {
  toolTabs.forEach((tab,i) => {
    const selected = i===index;
    const panel = document.getElementById(tab.getAttribute('aria-controls'));
    tab.tabIndex = selected ? 0 : -1;
    tab.setAttribute('aria-selected',String(selected));
    panel.setAttribute('role','tabpanel');
    panel.setAttribute('aria-labelledby',tab.id);
    panel.tabIndex = 0;
    panel.hidden = !selected;
  });
  if (focus) toolTabs[index].focus({preventScroll:true});
}
toolTabs.forEach((tab,i) => {
  tab.onclick = () => selectTool(i);
  tab.onkeydown = event => {
    const n=toolTabs.length;
    const next={ArrowLeft:(i+n-1)%n,ArrowRight:(i+1)%n,Home:0,End:n-1}[event.key];
    if (next===undefined) return;
    event.preventDefault();
    selectTool(next,true);
  };
});
selectTool(0);
$('.toolTabs').hidden=false;

const menu = $('.menu');
function openMenu(isOpen) {
  menu.setAttribute('aria-expanded', String(isOpen));
  $('#links').classList.toggle('open',isOpen);
}
menu.onclick = () => openMenu(menu.getAttribute('aria-expanded') === 'false');
document.addEventListener('click', event => { if (!menu.contains(event.target)) openMenu(false); });
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && $('#links').classList.contains('open')) { openMenu(false); menu.focus(); }
});

const scenes = [
  ['stillness.png','A smiling Buddha meditates by a lotus pond as an envelope floats away.'],
  ['tea.png','A smiling Buddha enjoys tea beneath a pine tree, beside a sealed letter.']
];
function setScene(index) {
  for (const img of [$('#scene'),$('#zero-image')]) {
    const [src,alt] = scenes[index];
    if (img.getAttribute('src') !== src) img.src = src;
    img.alt = alt;
  }
  all('[data-scene]').forEach(el => el.setAttribute('aria-pressed',String(Number(el.dataset.scene) === index)));
}
all('[data-scene]').forEach(el => { el.onclick = () => setScene(Number(el.dataset.scene)); });
setScene(0);

const samples = [
  ['Maya Ellis','Tea on Saturday?','10:24','I booked us a table by the garden.','I booked us a table by the garden at eleven. They’re serving the first spring tea and those little almond cakes you liked. I saved you a copy of their new print, too.', 'tea',scenes[1][1]],
  ['Jon Park','The Sunday workshop','09:42','The print studio is ours until noon.','The print studio is ours until noon. I’ll bring the paper and ink if you can bring the blocks. I’d love to try this one in two colours.', 'stillness',scenes[0][1]],
  ['The Field Journal','A moment of stillness','08:30','This month’s cover is ready.','Here’s a first look at the cover of our spring issue. The illustrator started with the tiny envelope, then drew the whole scene around it.','stillness',scenes[0][1]],
  ['Iris Bell','Prints for the studio','Yesterday','The proofs came back this morning.','The colours on the first print came out beautifully. I’ll leave the set on your desk before lunch.','tea',scenes[1][1]]
];
const folders = {Inbox:'inbox', Pinned:'pin', Snoozed:'clock', Archive:'archive', Files:'files'};
let mail, box, selected;
const search = $('#search');
const visibleIn = folder => mail.filter(m => folder === 'Files' ? m.filePinned : folder === 'Pinned' ? m.pinned : m.box === folder);
const dialog = $('#attachment');
let previewed;
const fileName = m => ['Garden tea.png','Woodblock.png','Spring cover.png','Tea proof.png'][m.id];
const pinLabel = m => icon('pin')+(m.filePinned ? 'Unpin file' : 'Pin to Files');
function fileCard(m) {
  const [from,,,,,picture,alt] = m.content;
  return '<div class="file-card"><button class="open-file" data-file="'+m.id+'" aria-haspopup="dialog" aria-label="Preview '+fileName(m)+'">'+
    '<img src="'+picture+'.png" alt="'+alt+'"><span>'+icon('search')+fileName(m)+'</span></button>'+
    '<button class="pin-file" data-file-pin="'+m.id+'" aria-pressed="'+m.filePinned+'" aria-label="'+(m.filePinned?'Unpin ':'Pin ')+fileName(m)+(m.filePinned?'':' to Files')+'">'+pinLabel(m)+'</button>'+
    (box==='Files'?'<small>From '+from+'</small>':'')+'</div>';
}
function focusFile(m, selector) {
  const area = box==='Files' ? '#file-grid ' : '#reader ';
  const target = $(area+'['+selector+'="'+m.id+'"]') || $(area+'[data-file]') || $('#folders [aria-pressed="true"]');
  target?.focus({preventScroll:true});
}
function updatePinButton() {
  $('#pin-attachment').innerHTML = pinLabel(previewed);
  $('#pin-attachment').setAttribute('aria-pressed', String(previewed.filePinned));
}
function previewFile(m) {
  previewed = m;
  $('#attachment-name').textContent = fileName(m);
  $('#attachment-source').textContent = 'From '+m.content[0];
  $('#attachment img').src = m.content[5]+'.png';
  $('#attachment img').alt = m.content[6];
  updatePinButton();
  dialog.showModal();
}
function toggleFilePin(m) {
  m.filePinned = !m.filePinned;
  render();
  if (box !== 'Files') $('#hint').innerHTML = m.filePinned ?
    'Pinned to <strong>Files</strong>. You can clear your inbox and still open this attachment.' : 'File unpinned. The original attachment stays in the message.';
}
$('#pin-attachment').onclick = () => {
  toggleFilePin(previewed);
  updatePinButton();
};
$('#close-attachment').onclick = () => dialog.close();
dialog.addEventListener('close', () => focusFile(previewed, 'data-file'));
function avatar(m) {
  const initials = m.content[0].split(' ').map(part => part[0]).join('').slice(0,2);
  return '<span class="avatar a'+m.id+'">'+initials+'</span>';
}
const previewHint = $('#hint').innerHTML;
function render() {
  const count = visibleIn('Inbox').length;
  const zero = box === 'Inbox' && count === 0;
  $('#folders').innerHTML = Object.entries(folders).map(([name,glyph]) =>
    '<button data-box="'+name+'" aria-pressed="'+(box===name)+'">'+icon(glyph)+name+'<span>'+visibleIn(name).length+'</span></button>').join('');
  $('#inbox').hidden = zero || box === 'Files';
  $('#sample-files').hidden = box !== 'Files';
  $('#zero').hidden = !zero;
  $('#clear-inbox').hidden = count === 0;
  $('#reset-inbox').hidden = count !== 0;
  $('#hint').innerHTML = !count ? 'Your sample inbox is clear. <strong>Reset demo</strong> brings the messages back.' :
    previewHint;
  if (box === 'Files') {
    const files = visibleIn('Files');
    $('#file-grid').innerHTML = files.map(fileCard).join('') ||
      '<div class="back">'+icon('files')+'<h3>No files pinned yet</h3><p>Choose <strong>Pin to Files</strong> beside an attachment to keep it here.</p>'+
      '<button data-box="'+(count?'Inbox':'Archive')+'">Browse sample messages</button></div>';
    $('#hint').textContent = 'Pinned files stay here when you clear your inbox. Reset demo removes your pins.';
    return;
  }
  if (zero) {
    if (visibleIn('Files').length) $('#hint').innerHTML = 'Inbox clear. Your pinned attachments are still in <strong>Files</strong>.';
    return;
  }
  const rows = visibleIn(box).filter(m => m.content.slice(0,5).join(' ').toLowerCase().includes(search.value.toLowerCase().trim()));
  if (!rows.includes(selected)) selected = rows[0];
  $('#box-title').textContent = box;
  $('#box-total').textContent = rows.length;
  $('#messages').innerHTML = rows.map(m => {
    const [from,title,time,summary] = m.content;
    return '<button data-id="'+m.id+'" aria-pressed="'+(selected===m)+'">'+avatar(m)+'<span><time>'+time+'</time><b>'+from+'</b><strong>'+title+'</strong><small>'+summary+'</small></span></button>';
  }).join('') || '<p class="empty">'+(search.value.trim()?'No matches.':'No messages here.')+'</p>';
  if (!selected) {
    $('#reader').innerHTML = '<div class="back">'+icon(folders[box])+'<p>'+(search.value.trim()?'Try another search.':'This folder is empty.')+'</p><button data-box="Inbox">Back to Inbox</button></div>';
    return;
  }
  const [from,title,time,,body] = selected.content;
  const button = (action,glyph,label,pressed) => '<button class="tool" data-action="'+action+'" title="'+label+'" aria-label="'+label+'"'+(pressed?' aria-pressed="true"':'')+'>'+icon(glyph)+'</button>';
  $('#reader').innerHTML = '<div class="reader-top"><h3>'+title+'</h3><div class="tools">'+
    button('pin','pin',selected.pinned?'Unpin':'Pin',selected.pinned)+
    (selected.box==='Inbox'?button('snooze','clock','Snooze')+button('archive','archive','Archive'):button('restore','restore','Move to Inbox'))+
    '</div></div><div class="person">'+avatar(selected)+'<b>'+from+'</b><time>'+time+'</time></div><p>'+body+'</p>'+fileCard(selected);
}
function chooseBox(name) {
  box = name;
  search.value = '';
  search.hidden = true;
  $('#search-toggle').setAttribute('aria-expanded','false');
  selected = null;
  render();
}
function reset() {
  mail = samples.map((content,id) => ({content,id,box:'Inbox',pinned:id===1,filePinned:false}));
  chooseBox('Inbox');
}
function clearSample() {
  mail.forEach(m => { if (m.box === 'Inbox') m.box = 'Archive'; });
  chooseBox('Inbox');
}
$('#preview').addEventListener('click', event => {
  const b = event.target.closest('button');
  if (!b) return;
  const {id,box:next,action,file,filePin} = b.dataset;
  if (file !== undefined) return previewFile(mail[Number(file)]);
  if (filePin !== undefined) {
    const m = mail[Number(filePin)];
    toggleFilePin(m);
    focusFile(m, 'data-file-pin');
    return;
  }
  if (next) { chooseBox(next); $('#folders [aria-pressed="true"]').focus({preventScroll:true}); }
  if (id !== undefined) { selected = mail[Number(id)]; render(); $('#messages [aria-pressed="true"]').focus({preventScroll:true}); }
  if (action && selected) {
    if (action==='pin') selected.pinned = !selected.pinned;
    else selected.box = {snooze:'Snoozed',archive:'Archive',restore:'Inbox'}[action];
    render();
    const focus = !$('#zero').hidden ? $('#zero h2') : $('#reader [data-action="'+action+'"]') || $('#messages [aria-pressed="true"]') || $('#reader [data-box]');
    focus?.focus({preventScroll:true});
  }
});
search.addEventListener('input',render);
$('#search-toggle').onclick = () => {
  search.hidden = !search.hidden;
  $('#search-toggle').setAttribute('aria-expanded',String(!search.hidden));
  if (search.hidden) { search.value = ''; render(); } else search.focus();
};

$('[data-zero]').onclick = clearSample;
$('#clear-inbox').onclick = () => { clearSample(); $('#zero h2').focus({preventScroll:true}); };
$('#reset-inbox').onclick = () => { reset(); $('#clear-inbox').focus({preventScroll:true}); };
reset();

const guides = {
  Mac: ['Universal DMG','Download for Mac'],
  Windows: ['x64 EXE','Download for Windows'],
  Linux: ['TAR.GZ','Download for Linux'],
  iPhone: ['Xcode project','Get iPhone project'],
  iPad: ['Xcode source','Download the source ZIP']
};
// Published checkouts use the release. A locally packaged site supplies a relative directory.
const downloadBase = window.buddhaDownloadBase || 'downloads/';
for (const a of all('a[href^="downloads/"]')) a.href = downloadBase + a.getAttribute('href').slice('downloads/'.length);
const platforms = all('#platforms button');
function selectPlatform(name) {
  platforms.forEach(b => b.setAttribute('aria-pressed',String(b.textContent===name)));
  const [format,cta] = guides[name];
  const guide = $('#guide-'+name);
  const {version,file,commit} = guide.dataset;
  const size = window.buddhaPackages[file];
  $('#product').textContent = 'Buddha Mail for '+name;
  $('#version').textContent = version+' · '+format+(size?' · '+size:'');
  const download = $('#download');
  if (name === 'iPad') {
    download.href = 'https://github.com/adrianchatto/lumen-mail/archive/'+commit+'.zip';
    download.innerHTML = icon('download')+cta;
    download.removeAttribute('aria-disabled');
    download.removeAttribute('download');
  } else if (size) {
    download.href = downloadBase+file;
    download.setAttribute('download','');
    download.innerHTML = icon('download')+cta;
    download.removeAttribute('aria-disabled');
  } else {
    download.removeAttribute('href');
    download.textContent = 'Build unavailable';
    download.setAttribute('aria-disabled','true');
  }
  $('#sums').hidden = !size || name === 'iPad';
  $('#how').replaceChildren(guide.content.cloneNode(true));
  $('#how').querySelectorAll('pre').forEach(pre => {
    const b = document.createElement('button');
    b.textContent = 'Copy command';
    b.onclick = async () => {
      try { await navigator.clipboard.writeText(pre.textContent.trimEnd()); b.textContent = 'Copied'; }
      catch { b.textContent = 'Select and copy manually'; }
    };
    pre.after(b);
  });
}
platforms.forEach(button => { button.onclick = () => selectPlatform(button.textContent); });
all('[data-platform]').forEach(a => { a.onclick = () => selectPlatform(a.dataset.platform); });
const ipadOS = /iPad/.test(navigator.userAgent) ||
  (/Macintosh|MacIntel/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
selectPlatform(ipadOS?'iPad':/iPhone/.test(navigator.userAgent)?'iPhone':/Windows/.test(navigator.userAgent)?'Windows':/Linux/.test(navigator.userAgent)?'Linux':'Mac');

// This self-contained example never talks to a mailbox.
(() => {
  const examples = [...$('#zenMessages').content.children].map(article =>
    [...article.children].map(el => el.textContent)
  );
  const panel = document.querySelector('#zenExample');
  let index = 0, later = 0, todo = 0;
  function paint() {
    const item = examples[index];
    const copy = item ? [`${index + 1} of ${examples.length}  ·  ${item[0]}`,item[1],item[2]]
      : ['Session complete','Take a breath.',`${index - later - todo} done · ${later} for later · ${todo} to do`];
    panel.replaceChildren(...['small','h3','p'].map((tag,i) => {
      const node = document.createElement(tag);
      node.textContent = copy[i];
      return node;
    }));
    if (!item) {
      const art = document.createElement('img');
      art.src = 'bonsai.png';
      art.alt = 'A smiling Buddha waters a small bonsai tree.';
      art.width = 1984;
      art.height = 793;
      panel.prepend(art);
    }
    document.querySelectorAll('[data-zen]').forEach(b => { b.hidden = (b.dataset.zen === 'reset') === !!item; });
  }
  document.querySelectorAll('[data-zen]').forEach(b => b.addEventListener('click', () => {
    if (b.dataset.zen === 'reset') { index = 0; later = 0; todo = 0; }
    else {
      index++;
      if (b.dataset.zen === 'later') later++;
      if (b.dataset.zen === 'todo') todo++;
    }
    paint();
    if (b.hidden) document.querySelector('[data-zen]:not([hidden])').focus({preventScroll:true});
  }));
  paint();
})();

// Keep the manual readable as ordinary disclosure panels without JavaScript.
{
  const book = document.querySelector('#manual');
  const topics = Array.from(book.querySelectorAll('details'));
  const input = book.querySelector('#bookSearch');
  const expand = book.querySelector('#bookExpand');
  const count = book.querySelector('#bookCount');
  const visible = () => topics.filter(t => !t.hidden);
  const label = () => {
    expand.textContent = visible().every(t => t.open) ? 'Collapse all' : 'Expand all';
  };
  const filterBook = () => {
    const words = input.value.trim().toLowerCase().split(/\s+/);
    for (const item of topics) {
      const text = item.textContent.toLowerCase();
      item.hidden = !words.every(word => text.includes(word));
    }
    const n = visible().length;
    count.textContent = n ? n + (n === 1 ? ' chapter' : ' chapters') : 'No matches. Try a shorter search.';
    expand.disabled = !n;
    label();
  };
  input.addEventListener('input',filterBook);
  expand.addEventListener('click',()=>{
    const next = !visible().every(item => item.open);
    visible().forEach(item => { item.open = next; });
    label();
  });
  topics.forEach(t => t.addEventListener('toggle',label));
  const openBookmark = () => {
    const topic = topics.find(t => '#'+t.id === location.hash);
    if (!topic) return;
    input.value = '';
    filterBook();
    topic.open = true;
    topic.scrollIntoView({block:'start'});
  };
  window.addEventListener('hashchange',openBookmark);
  let beforePrint;
  book.querySelector('#bookPrint').addEventListener('click',()=>{
    beforePrint = topics.map(t => [t.open,t.hidden]);
    document.body.classList.add('printManual');
    topics.forEach(t => { t.hidden=false; t.open=true; });
    window.print();
  });
  window.addEventListener('afterprint',()=>{
    if(!beforePrint)return;
    document.body.classList.remove('printManual');
    topics.forEach((t,i)=>{[t.open,t.hidden]=beforePrint[i]});
    beforePrint=null;
  });
  book.querySelector('.bookTools').hidden=false;
  filterBook();
  openBookmark();
}

// Each route pairs the visible controls with a sample-mail screen.
{
 const routes = {
 install:[['login-desktop','Install Buddha Mail','Click Connect for live mail','Use an app-specific password',9,94],['login','Enter your iCloud Mail address','Paste an app-specific password','Tap Connect iCloud Mail',50,44]],
 inbox:[['desktop','Select Inbox','Choose Smart or All mail','Open a message',10,52],['day','Open Inbox','Choose Smart or All mail','Tap a message',47,31]],
 senders:[['nav-Review','Open Review','Choose Review or Declined','Select a domain',12,43],['review','Open Sender Review','Choose Pending or Declined','Select a domain',49,26]],
 pins:[['nav-Pins','Pin the message','Open Pins','Check the subject',10,47],['pins','Pin the message','Open Pinned','Check the subject',76,36]],
 'at-desk':[['zenHome','Refresh Inbox','Open My day','Select the message under Back at my desk',31,49],['day','Swipe left on a message','Tap At desk','Look for the computer icon',71,65]],
 archive:[['desktop','Select a message','Choose Archive','Check Archive in the sidebar',50,5],['day','Find the Inbox row','Swipe right with default gestures','Check Archive in Mailboxes',43,65]],
 search:[['desktop','Click Search mail','Enter a sender or subject','Check the matching messages',29,5],['day','Tap Search mail','Enter a sender or subject','Check the matching messages',46,94]],
 compose:[['compose','Choose Compose','Add recipients and subject','Attach files before sending',35,5],['day','Tap the pencil','Add recipients and subject','Check attachments before sending',90,10]],
 files:[['desktop','Open Files','Choose Pinned files','Select a saved copy',15,14],['day','Tap Files','Choose Pinned files','Select a saved copy',88,31]],
 snooze:[['desktop','Select a message','Click the clock','Choose a return time',60,5],['day','Find an Inbox message','Choose Snooze','Check Snoozed',41,68]],
 'my-day':[['zenHome','Open My day','Find Today','Choose a priority',41,58],['day','Enable Zen Mode','Tap My day','Choose a priority',17,25]],
 focus:[['zenHome','Open My day','Choose Five-minute clear','Work through one message at a time',59,39],['day','Enable Zen Mode','Tap Five-minute clear','Work through one message at a time',74,25]],
 tasks:[['desktop','Open Tasks','Choose a task or reminder','Set a time for reminders',7,15],['day','Open Mailboxes','Choose Tasks & Reminders','Tap +',10,10]],
 shortcuts:[['desktop','Open Settings','Find swipe controls','Review each direction',16,8],['day','Open Settings','Find swipe controls','Review each direction',76,10]],
 sync:[['desktop','Check the account','Refresh Inbox','Compare the same message',41,11],['day','Open Inbox','Pull down to refresh','Compare the same message',18,16]],
 troubleshooting:[['desktop','Open Inbox','Switch to All mail','Check Review for held mail',39,17],['day','Open Inbox','Switch to All mail','Check Sender Review',55,31]]
 };
 const host='https://adrianchatto.github.io/lumen-mail/guide/';
 const figures=[];
 const bundled=document.querySelector('#screen-desktop');
 const screens=new Map();
 function paint(canvas,file){
  canvas.dataset.screen=file;
  if(!screens.has(file)){
   const data=document.getElementById('screen-'+file).content.textContent.trim();
   const bytes=Uint8Array.from(atob(data),c=>c.charCodeAt(0));
   screens.set(file,createImageBitmap(new Blob([bytes],{type:'image/webp'})));
  }
  screens.get(file).then(bitmap=>{
   if(canvas.dataset.screen!==file)return;
   canvas.width=bitmap.width;
   canvas.height=bitmap.height;
   canvas.getContext('2d').drawImage(bitmap,0,0);
  }).catch(()=>{canvas.closest('span').hidden=true});
 }
 function show(phone){
  for(const [figure,pair] of figures){
   const [file,a,b,c,x,y]=pair[Number(phone)];
   const src=host+file+'.webp';
   figure.classList.toggle('phoneGuide',phone);
   figure.querySelectorAll('button').forEach((el,i)=>el.setAttribute('aria-pressed',String(i===Number(phone))));
   figure.querySelectorAll('li').forEach((el,i)=>el.textContent=[a,b,c][i]);
   const link=figure.querySelector('a');
   link.href=src;
   const canvas=figure.querySelector('canvas');
   if(canvas){
    canvas.setAttribute('aria-label',(phone?'iPhone':'Desktop')+' sample screen · '+[a,b,c].join(' → '));
    canvas.dataset.screen=file;
    if(canvas.closest('details').open)paint(canvas,file);
    const mark=figure.querySelector('i');
    mark.style.left=x+'%'; mark.style.top=y+'%';
   }
  }
 }
 for(const [id,pair] of Object.entries(routes)){
  const target=document.querySelector('#manual-'+id+' .chapterText');
  if(!target)continue;
  const figure=document.createElement('figure');
  figure.className='guideSwitch';
  const embed=bundled && typeof createImageBitmap==='function';
  figure.innerHTML='<div role="group" aria-label="Visual guide device"><button type="button">Desktop</button><button type="button">iPhone</button></div><ol><li></li><li></li><li></li></ol><a target="_blank" rel="noopener">'+(embed?'<span><canvas role="img"></canvas><i aria-hidden="true"></i></span>':'')+'View full-size sample screen ↗</a>';
  figure.querySelectorAll('button').forEach((el,i)=>el.onclick=()=>show(i===1));
  target.closest('details').addEventListener('toggle',e=>{
   const canvas=figure.querySelector('canvas');
   if(canvas && e.target.open)paint(canvas,canvas.dataset.screen);
  });
  target.prepend(figure); figures.push([figure,pair]);
 }
 const device=new URLSearchParams(location.search).get('device');
 show(device ? device==='iphone' : matchMedia('(max-width: 650px)').matches);
}
