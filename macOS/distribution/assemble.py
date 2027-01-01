"""Assemble a self-contained universal app in a disposable build directory."""
from pathlib import Path
import shutil, subprocess, sys, os, zipfile, plistlib
here=Path(__file__).resolve().parent
src=here.parent
out=Path.cwd()
py=out/'expanded/Python_Framework.pkg/Payload/Versions/3.14'
app=out/'Buddha Mail.app'
contents=app/'Contents'
bin=contents/'MacOS'
res=contents/'Resources'
libs=contents/'Frameworks'
licenses=res/'Notices'
def run(*cmd):
    subprocess.run([str(s) for s in cmd],check=True)
def read(*cmd):
    return subprocess.check_output([str(s) for s in cmd],text=True)
def copy(source,dest,executable=False):
    shutil.copyfile(source,dest)
    dest.chmod(0o755 if executable else 0o644)
def sign(path):
    run('codesign','--force','--sign','-','--timestamp=none',path)
def link_inside(path):
    deps=read('otool','-arch','arm64','-L',path)
    args=[]
    if path.suffix=='.dylib':
        args.extend(['-id','@executable_path/../Frameworks/'+path.name])
    for line in deps.splitlines()[1:]:
        name=line.strip().split(' (compatibility')[0]
        if name.startswith('/Library/Frameworks/Python.framework/'):
            lib=Path(name).name
            if lib=='Python':lib='libpython3.14.dylib'
            if lib==path.name:continue
            if not (libs/lib).is_file():raise ValueError(name)
            args.extend(['-change',name,'@executable_path/../Frameworks/'+lib])
        elif not name.startswith(('/System/','/usr/lib/','@executable_path/../Frameworks/')):
            raise ValueError(name)
    if args:run('install_name_tool',*args,path)
    run('lipo',path,'-verify_arch','x86_64','arm64')
    sign(path)
if not (py/'Python').is_file():sys.exit('Missing expanded CPython package.')
if app.is_dir():shutil.rmtree(app)
for d in (bin,res/'ui',libs,licenses):d.mkdir(parents=True)
info=plistlib.loads((src/'Info.plist').read_bytes())
(contents/'Info.plist').write_bytes(plistlib.dumps(info))
for name in ('app.js','gestures.js','index.html','style.css','selection.js','organizer.js','organizer.css','workspace.js','workspace.css','actions.js','domains.js','review.js','review.css','inbox.js','inbox.css','mail-reader.js','files.css','files.js',
             'zen.js','zen.css','bonsai.png','stillness.png','tea.png','icon.png','inbox-landscape.jpg'):copy(src/'ui'/name,res/'ui'/name)
for name in ('engine.py','mail_html.py'):copy(src/'src'/name,res/name)
# Optional personal build setting. Never used for authentication.
suggestion=os.getenv('BUDDHA_MAIL_SENDER') or os.getenv('LUMEN_SENDER')
if suggestion:
    (res/'SuggestedSender.txt').write_text(suggestion.strip())
icons=out/'Buddha.iconset'
icons.mkdir(exist_ok=True)
run('swift',src/'src/icon.swift',src/'ui/icon.png',icons)
run('iconutil','-c','icns',icons,'-o',res/'Buddha.icns')
# Only the runtime, Python source modules and binary extensions used by mail.
# No developer tools, tests, pip, site-packages or bytecode caches.
stdlib=py/'lib/python3.14'
with zipfile.ZipFile(res/'stdlib.zip','w',compression=zipfile.ZIP_STORED) as archive:
    for path in sorted(stdlib.rglob('*.py')):
        rel=path.relative_to(stdlib)
        if len(rel.parts)>1 and rel.parts[0] not in ('asyncio','collections','concurrent','email','encodings','html','http','importlib','json','logging','pathlib','re','string','sysconfig','tomllib','urllib','xml','xmlrpc','compression','unittest','zipfile','zoneinfo'):continue
        if 'test' in rel.parts or path.name.startswith('_sysconfigdata'):continue
        archive.write(path,str(rel))
copy(stdlib/'LICENSE.txt',licenses/'Python.txt')
copy(out/'openssl-license.txt',licenses/'OpenSSL.txt')
(licenses/'Components.txt').write_text('''Buddha Mail {version}

CPython 3.14.11 from the Python Software Foundation macOS universal2 distribution.
The embedded subset is relocated, locally signed and configured for isolated use
as a mail worker. Standard library sources are stored in a ZIP archive.
See Python.txt for copyright and licensing notices.

OpenSSL 3.5.10, Copyright 1998–2026 The OpenSSL Project Authors.
Distributed under the Apache License 2.0. See OpenSSL.txt.
The macOS libraries have relocated load paths and local signatures.
'''.format(version=info['CFBundleShortVersionString']))
copy(py/'Python',libs/'libpython3.14.dylib',True)
for name in ['libssl.3.dylib','libcrypto.3.dylib']:copy(py/'lib'/name,libs/name,True)
modules='''_asyncio _bisect _blake2 _bz2 _codecs_cn _codecs_hk _codecs_iso2022 _codecs_jp _codecs_kr _codecs_tw _csv _decimal _hashlib _heapq _hmac _json _lzma _md5 _multibytecodec _pickle _posixsubprocess _queue _random _sha1 _sha2 _sha3 _socket _ssl _statistics _struct _uuid _zoneinfo array binascii cmath fcntl grp math mmap pyexpat resource select termios unicodedata zlib'''.split()
for name in modules:
    source,=(stdlib/'lib-dynload').glob(name+'.*.so')
    copy(source,libs/source.name,True)
for path in sorted(libs.iterdir()):link_inside(path)
run('clang','-O2','-arch','arm64','-arch','x86_64','-mmacosx-version-min=13.0',
    '-Wl,-headerpad_max_install_names','-I'+str(py/'include/python3.14'),
    here/'engine.c',libs/'libpython3.14.dylib','-o',bin/'BuddhaEngine')
link_inside(bin/'BuddhaEngine')
for cpu in ['arm64','x86_64']:
    run('swiftc','-target',cpu+'-apple-macosx13.0','-D','PORTABLE','-O',
        src/'src/main.swift',src/'src/Trackpad.swift',src/'src/AppleServices.swift',src/'src/MailImages.swift',src/'src/Files.swift','-o',out/('BuddhaMail-'+cpu))
run('lipo','-create',out/'BuddhaMail-arm64',out/'BuddhaMail-x86_64','-output',bin/'BuddhaMail')
run('codesign','--force','--sign','-','--timestamp=none',app)
run('codesign','--verify','--deep','--strict',app)
for path in [*libs.iterdir(),*bin.iterdir()]:
    run('lipo',path,'-verify_arch','x86_64','arm64')
    deps=read('otool','-L',path)
    for line in deps.splitlines():
        if not line.startswith('\t'):continue
        target=line.strip().split(' (compatibility')[0]
        if not target.startswith(('/usr/lib/','/System/','@executable_path/../Frameworks/','@rpath/libswift')):
            raise RuntimeError('Unexpected dependency '+target)
print('Verified both architectures and native dependencies in',app)
