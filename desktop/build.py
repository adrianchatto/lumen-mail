"""Build the Linux bundle and x64 Windows installer using Python 3 and the .NET SDK."""
from pathlib import Path
import hashlib, os, shutil, struct, subprocess, sys, tarfile, tempfile, urllib.request, zipfile

HERE = Path(__file__).resolve().parent
MAC = HERE.parent / 'macOS'
OUT = Path(os.environ.get('BUDDHA_MAIL_BUILD', os.environ.get('LUMEN_BUILD', HERE / 'build'))).resolve()
OUT.mkdir(parents=True, exist_ok=True)
ASSETS = OUT / 'artifacts'
ASSETS.mkdir(exist_ok=True)
VERSION = '1.5.9'
PREFIX = 'Buddha-Mail-' + VERSION


def download(file, url, sha):
    path = OUT / file
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        print('Downloading',url)
        with urllib.request.urlopen(url, timeout=90) as response, path.open('wb') as stream:
            shutil.copyfileobj(response, stream)
    if hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        raise ValueError('Download checksum mismatch: ' + str(path))
    return zipfile.ZipFile(path)


def nuget(name, version, sha):
    return download('downloads/'+name+'.zip',
        f'https://api.nuget.org/v3-flatcontainer/{name}/{version}/{name}.{version}.nupkg',sha)


def shared(root):
    ui = root / 'ui'
    ui.mkdir(parents=True)
    for source in (MAC/'ui').iterdir():
        if source.suffix not in ('.js','.css','.html','.jpg','.png'):
            continue
        target = ui / source.name
        if source.suffix in ('.jpg','.png'):
            shutil.copyfile(source,target)
            continue
        text = source.read_text(encoding='utf-8')
        text=text.replace('⌘','Ctrl+').replace('this Mac','this computer')
        text=text.replace('Enter it in the secure Mac dialog. Your login Keychain stores it.',
                          'Enter it in Buddha Mail. Your encrypted profile is saved on this computer.')
        if source.name=='index.html':
            text=text.replace('<script defer src="app.js">','<link rel="stylesheet" href="desktop.css">'
                '<script defer src="desktop.js"></script><script defer src="demo.js"></script><script defer src="app.js">')
            for marker, keys in [('data-do="compose"','Control+n'),('id="search"','Control+k Control+f'),
                                 ('data-do="refresh"','Control+r'),('data-do="settings"','Control+,'),
                                 ('data-do="keyboardHelp"','F1'),('data-do="send"','Control+Enter')]:
                text=text.replace(marker, marker+' aria-keyshortcuts="'+keys+'"')
            text=text.replace('title="Keyboard shortcuts"','title="Keyboard shortcuts (F1)"')
        if source.name=='app.js':
            text=text.replace('bridge=window.webkit.messageHandlers.lumen','bridge=window.lumenClient')
            text=text.replace("function account(msg=connectionIssue?.message||''){",
                              "function account(msg=connectionIssue?.message||''){\n if(window.mailDemo.setup(msg))return;")
            text=text.replace('else if(!state.rows.length)account();','else if(!state.rows.length){account();window.lumenClient.ready()}')
            text=text.replace("if(e.metaKey&&e.key==='Enter'", "if((e.metaKey||e.ctrlKey)&&e.key==='Enter'")
            text=text.replace("['Escape','Close a dialog", "['Ctrl+Enter','Send the open draft'],['Escape','Close a dialog")
        target.write_text(text, encoding='utf-8', newline='\n')
    for file in ('desktop.js','desktop.css','demo.js'):
        shutil.copyfile(HERE/file,ui/file)
    for name in ('stillness.png', 'tea.png', 'icon.png', 'inbox-landscape.jpg'):
        if not (ui/name).is_file():
            raise FileNotFoundError('Missing Buddha Mail artwork: ' + name)
    assert 'window.lumenClient?.remoteImages' in (ui/'mail-reader.js').read_text(encoding='utf-8')
    assert 'desktop.js' in (ui/'index.html').read_text(encoding='utf-8')
    assert 'demo.js' in (ui/'index.html').read_text(encoding='utf-8')
    assert 'bridge=window.lumenClient' in (ui/'app.js').read_text(encoding='utf-8')
    assert 'window.mailDemo.setup(msg)' in (ui/'app.js').read_text(encoding='utf-8')
    assert 'lumenClient.ready()' in (ui/'app.js').read_text(encoding='utf-8')
    assert 'createTask' in (ui/'workspace.js').read_text(encoding='utf-8')


def worker(folder):
    for file in ('vault.py','backend.py','documents.py'):
        shutil.copyfile(HERE/file,folder/file)
    for name in ('engine.py', 'mail_html.py'):
        shutil.copyfile(MAC/'src'/name, folder/name)


def linux(work):
    folder=work / PREFIX
    shared(folder)
    worker(folder)
    for name in ('linux.py','icon.png'):
        shutil.copyfile(HERE/name,folder/name)
    shutil.copyfile(HERE/'linux-install.sh',folder/'install.sh')
    (folder/'install.sh').chmod(0o755)
    with tarfile.open(ASSETS/(PREFIX+'-linux.tar.gz'),'w:gz',compresslevel=9) as archive:
        def strip_owner(info):
            info.uid=info.gid=0
            info.uname=info.gname='root'
            return info
        archive.add(folder,arcname=PREFIX,filter=strip_owner)


def windows(work):
    target=work/'windows'
    shared(target)
    runtime=target/'runtime'
    runtime.mkdir()
    python=download('python.zip','https://www.python.org/ftp/python/3.14.11/python-3.14.11-embed-amd64.zip',
        '52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964')
    python.extractall(runtime)
    worker(runtime)
    shutil.copyfile(HERE/'windows_bridge.py',runtime/'windows_bridge.py')
    web=nuget('microsoft.web.webview2','1.0.4402.50',
        'ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b')
    refs=nuget('microsoft.netframework.referenceassemblies.net48','1.0.3',
        '8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2')
    for path in ('lib/net462/Microsoft.Web.WebView2.Core.dll','lib/net462/Microsoft.Web.WebView2.WinForms.dll',
                 'runtimes/win-x64/native/WebView2Loader.dll','LICENSE.txt','NOTICE.txt'):
        (target/Path(path).name).write_bytes(web.read(path))
    dotnet=os.environ.get('DOTNET','dotnet')
    line=subprocess.check_output([dotnet,'--list-sdks'],text=True).strip().splitlines()[-1]
    compiler=Path(line.split('[',1)[1].rstrip(']'))/line.split()[0]/'Roslyn/bincore/csc.dll'
    png=(HERE/'icon.png').read_bytes()
    if png[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II', png[16:24]) != (256, 256):
        raise ValueError('Windows requires a 256 x 256 PNG for the app icon')
    icon=work/'BuddhaMail.ico'
    icon.write_bytes(struct.pack('<HHHBBBBHHII',0,1,1,0,0,0,0,1,32,len(png),22)+png)
    cmd=[dotnet,str(compiler),'/nologo','/nostdlib','/deterministic','/optimize+','/target:winexe','/platform:x64',
         '/utf8output','/win32icon:'+str(icon)]
    for assembly in ('mscorlib','System','System.Core','System.Windows.Forms','System.Drawing','System.Web.Extensions',
                     'System.IO.Compression','System.Xml','System.Runtime.Serialization','Microsoft.CSharp'):
        dll=assembly+'.dll'
        (work/dll).write_bytes(refs.read('build/.NETFramework/v4.8/'+dll))
        cmd.append('/reference:'+str(work/dll))
    subprocess.run(cmd+['/reference:'+str(p) for p in target.glob('Microsoft*.dll')]+
                   ['/out:'+str(target/'Buddha Mail.exe'),str(HERE/'BuddhaMail.cs')],check=True)
    bundle=work/'Payload.zip'
    with zipfile.ZipFile(bundle,'w',zipfile.ZIP_DEFLATED,compresslevel=7) as zipout:
        for file in sorted(target.rglob('*')):
            if file.is_file():
                zipout.write(file,file.relative_to(target).as_posix())
    subprocess.run(cmd+['/resource:'+str(bundle)+',Payload.zip',
                        '/out:'+str(ASSETS/(PREFIX+'-windows-x64.exe')),str(HERE/'Setup.cs')],check=True)


if __name__=='__main__':
    with tempfile.TemporaryDirectory(dir=OUT) as directory:
        linux(Path(directory))
        if '--linux-only' not in sys.argv:
            windows(Path(directory))
    print('Packages:', ASSETS)
