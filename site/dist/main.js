'use strict';
const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const paths = {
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
    'Try archiving a message, or choose <strong>Clear inbox</strong> to see Inbox Zero.';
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
$('#try').onclick = reset;
$('[data-zero]').onclick = clearSample;
$('#clear-inbox').onclick = () => { clearSample(); $('#zero h2').focus({preventScroll:true}); };
$('#reset-inbox').onclick = () => { reset(); $('#clear-inbox').focus({preventScroll:true}); };
reset();

const guides = {
  Mac: ['1.5.1','Universal DMG','Buddha-Mail-1.5.1.dmg','Download for Mac',
    'macOS 13 or later on Apple silicon or Intel. The mail runtime is included.',[
      'Quit any previous version, check the download against the checksums and open the DMG in Finder.',
      'Drag Buddha Mail to Applications. Eject the disk image and open the installed app.',
      'This build is locally signed and has no Apple notarisation. If blocked, review <a href="https://support.apple.com/en-us/102445">Apple’s guidance</a> and verify the source before approving it. Keep your existing Keychain entries.']],
  Windows: ['1.5.1','x64 EXE','Buddha-Mail-1.5.1-windows-x64.exe','Download for Windows',
    '64-bit Windows 10 or 11 with .NET Framework 4.8 and the <a href="https://developer.microsoft.com/en-us/microsoft-edge/webview2/">Edge WebView2 Evergreen Runtime</a>.',[
      'Quit any previous version. This installer is unsigned. In PowerShell, compare the result with the supplied checksum before running it.<pre>Get-FileHash .\\Buddha-Mail-1.5.1-windows-x64.exe -Algorithm SHA256</pre>',
      'Run the verified EXE and confirm installation for your current Windows account.',
      'Open Buddha Mail from the Start menu. If WebView2 is missing, install the Evergreen Runtime from Microsoft.']],
  Linux: ['1.5.1','TAR.GZ','Buddha-Mail-1.5.1-linux.tar.gz','Download for Linux',
    'Ubuntu 24.04 or Debian 12 with a graphical desktop and an unlocked keyring.',[
      'Install the desktop dependencies in Terminal.<pre>sudo apt-get update &amp;&amp; sudo apt-get install -y python3 python3-gi gir1.2-gtk-3.0 gir1.2-webkit2-4.1 gir1.2-poppler-0.18 python3-gi-cairo python3-cryptography libsecret-tools gnome-keyring</pre>',
      'Save the package and checksums together. Quit any previous version and run as your regular user in a fresh folder.<pre>grep "  Buddha-Mail-1.5.1-linux.tar.gz$" SHA256SUMS.txt | sha256sum -c - &amp;&amp;\ntar -xzf Buddha-Mail-1.5.1-linux.tar.gz &amp;&amp;\nsh Buddha-Mail-1.5.1/install.sh</pre>',
      'Open Buddha Mail from Applications. After installing a new desktop keyring, you may need to sign out and back in.']],
  iPhone: ['1.3','Xcode project','Buddha-Mail-iPhone-1.3.zip','Get iPhone project',
    'You’ll need a Mac with Xcode, an Apple Account and an iPhone running iOS 17 or later.',[
      'On your Mac, check the ZIP against the checksums and unzip it. Open BuddhaMail.xcodeproj in Xcode.',
      'Select the BuddhaMail target. Under Signing &amp; Capabilities, select your Apple development team. Keep the same bundle ID and team when updating.',
      'Connect your iPhone, select it as the destination and press ⌘R. The included Start Here guide covers device setup and signing.']]
};
// Published checkouts use the release. A locally packaged site supplies a relative directory.
const downloadBase = window.buddhaDownloadBase || 'downloads/';
for (const a of all('a[href^="downloads/"]')) a.href = downloadBase + a.getAttribute('href').slice('downloads/'.length);
const platforms = all('#platforms button');
function selectPlatform(name) {
  platforms.forEach(b => b.setAttribute('aria-pressed',String(b.textContent===name)));
  const [version,format,file,cta,requires,steps] = guides[name];
  const size = window.buddhaPackages[file];
  $('#product').textContent = 'Buddha Mail for '+name;
  $('#version').textContent = version+' · '+format+(size?' · '+size:'');
  const download = $('#download');
  if (size) {
    download.href = downloadBase+file;
    download.innerHTML = icon('download')+cta;
    download.removeAttribute('aria-disabled');
  } else {
    download.removeAttribute('href');
    download.textContent = 'Build unavailable';
    download.setAttribute('aria-disabled','true');
  }
  $('#sums').hidden = !size;
  $('#how').innerHTML = '<h3>'+(name==='iPhone'?'Build for iPhone':'Install on '+name)+'</h3><p>'+requires+'</p><ol>'+steps.map(s=>'<li>'+s+'</li>').join('')+'</ol>';
  $('#how').querySelectorAll('pre').forEach(pre => {
    const b = document.createElement('button');
    b.textContent = 'Copy command';
    b.onclick = async () => {
      try { await navigator.clipboard.writeText(pre.textContent); b.textContent = 'Copied'; }
      catch { b.textContent = 'Select and copy manually'; }
    };
    pre.after(b);
  });
}
platforms.forEach(button => { button.onclick = () => selectPlatform(button.textContent); });
all('[data-platform]').forEach(a => { a.onclick = () => selectPlatform(a.dataset.platform); });
selectPlatform(/iPhone|iPad/.test(navigator.userAgent)?'iPhone':/Windows/.test(navigator.userAgent)?'Windows':/Linux/.test(navigator.userAgent)?'Linux':'Mac');

// This self-contained example never talks to a mailbox.
(() => {
  const examples = [
    ['Maya Patel', 'A table for Thursday', 'Can you confirm whether 7 pm works? I’ll book the table this afternoon.'],
    ['Jamie Wright', 'The print proofs are ready', 'Could you look over the cover before we send it to the printer on Friday?'],
    ['The garden team', 'Saturday morning', 'We’re meeting at the allotment at ten. Bring a mug for tea.']
  ];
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
