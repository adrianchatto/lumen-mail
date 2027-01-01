"""Check Ubuntu/Debian and Windows payloads offline, without opening a mail account."""
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import zipfile

from build import ASSETS, HERE, MAC, PREFIX, VERSION, shared


def verify(out, read):
    """Match the packaged interface against the current shared sources."""
    for path in (out / 'ui').iterdir():
        assert read('ui/' + path.name) == path.read_bytes(), path.name
    for name in ('stillness.png', 'tea.png', 'icon.png', 'bonsai.png', 'inbox-landscape.jpg'):
        assert read('ui/' + name) == (MAC / 'ui' / name).read_bytes()
    assert b"url('inbox-landscape.jpg')" in read('ui/style.css')
    if (out / 'ui/desktop.css').is_file():
        assert b"url('inbox-landscape.jpg')" in read('ui/desktop.css')
    assert b'<title>Buddha Mail</title>' in read('ui/index.html')
    assert b'Keyboard shortcuts' in read('ui/app.js')
    assert b'files.js' in read('ui/index.html') and b'files.css' in read('ui/index.html')
    assert b'demo.js' in read('ui/index.html') and b'Try a sample inbox' in read('ui/demo.js')
    assert b'aria-keyshortcuts="Control+Enter"' in read('ui/index.html')
    assert b'window.mailDemo.setup(msg)' in read('ui/app.js')
    assert b'pinnedFiles' in read('ui/files.js')
    assert any(b'domainSync' in read('ui/' + p.name) for p in (out / 'ui').glob('*.js'))
    assert b'domainSync' in read('engine.py') and b'domainSync' in read('backend.py')
    assert b'window.lumenClient.ready()' in read('ui/app.js')
    assert b'Keychain' not in read('ui/app.js')
    for name in ('engine.py', 'mail_html.py'):
        assert read(name) == (MAC / 'src' / name).read_bytes()
    for name in ('backend.py', 'vault.py', 'documents.py'):
        assert read(name) == (HERE / name).read_bytes()


def linux(out):
    location = out / 'linux'
    with tarfile.open(ASSETS / (PREFIX + '-linux.tar.gz'), 'r:gz') as bundle:
        for member in bundle.getmembers():
            assert member.name.split('/')[0] == PREFIX
            assert member.isfile() or member.isdir()
        bundle.extractall(location, filter='data')
    root = location / PREFIX
    verify(out, lambda name: (root / name).read_bytes())
    assert (root / 'linux.py').read_bytes() == (HERE / 'linux.py').read_bytes()
    assert b'domainSync' in (root / 'linux.py').read_bytes()
    assert (root / 'icon.png').read_bytes() == (HERE / 'icon.png').read_bytes()
    assert (root / 'install.sh').read_bytes() == (HERE / 'linux-install.sh').read_bytes()
    test_home = location / 'isolated home'
    env = dict(os.environ, HOME=str(test_home), XDG_DATA_HOME=str(test_home / 'share'),
               XDG_BIN_HOME=str(test_home / 'bin'))
    subprocess.run(['sh', str(root / 'install.sh')], check=True, env=env)
    assert os.access(test_home / 'bin/buddha-mail', os.X_OK)
    desktop = (test_home / 'share/applications/buddha-mail.desktop').read_text()
    assert 'Name=Buddha Mail\n' in desktop and 'Comment=Inbox zero. Inner peace.' in desktop
    app = test_home / 'share/buddha-mail/app'
    verify(out, lambda name: (app / name).read_bytes())
    subprocess.run([sys.executable, '-B', '-c', 'from backend import Backend; from vault import TestVault; '
                    'assert not Backend(TestVault(), None).handle({"action":"boot"})["connected"]'],
                   cwd=app, check=True, env=env)
    print('Linux bundle, isolated installer and offline worker passed.')


def windows(out):
    setup = (ASSETS / (PREFIX + '-windows-x64.exe')).read_bytes()
    assert setup.startswith(b'MZ')
    # Roslyn embeds the ZIP as a single .NET resource with no ZIP comment.
    end = setup.rfind(b'PK\x05\x06')
    assert end > 0
    with zipfile.ZipFile(io.BytesIO(setup[:end + 22])) as bundle:
        assert bundle.testzip() is None
        assert len(bundle.namelist()) == len(set(bundle.namelist()))
        assert all('..' not in name.split('/') and not name.startswith('/') for name in bundle.namelist())
        assert 'domainSync'.encode('utf-16le') in bundle.read('Buddha Mail.exe')
        assert 'https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section'.encode('utf-16le') in bundle.read('Buddha Mail.exe')
        for file in (setup, bundle.read('Buddha Mail.exe')):
            assert file.startswith(b'MZ')
            assert 'Buddha Mail'.encode('utf-16le') in file
            assert (VERSION + '.0').encode('utf-16le') in file
            assert (HERE / 'icon.png').read_bytes() in file
        for name in ('runtime/python.exe', 'WebView2Loader.dll', 'Microsoft.Web.WebView2.Core.dll',
                     'Microsoft.Web.WebView2.WinForms.dll'):
            assert bundle.read(name).startswith(b'MZ')
        verify(out, lambda name: bundle.read(name if name.startswith('ui/') else 'runtime/' + name))
        assert bundle.read('runtime/windows_bridge.py') == (HERE / 'windows_bridge.py').read_bytes()
        assert b'.' in bundle.read('runtime/python314._pth').splitlines()
    print('Windows executable, resources, ZIP integrity and offline UI parity passed.')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        shared(folder)
        if '--windows-only' not in sys.argv:
            linux(folder)
        if '--linux-only' not in sys.argv:
            windows(folder)
