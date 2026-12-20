"""Encrypted, per-user local profile. No secrets in the WebView or arguments."""
import ctypes
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def dpapi(data, protect):
    from ctypes import wintypes as wt

    class Blob(ctypes.Structure):
        _fields_ = [('size', wt.DWORD), ('ptr', ctypes.c_void_p)]

    buf = ctypes.create_string_buffer(data)
    src, dst = Blob(len(data), ctypes.addressof(buf)), Blob()
    library = ctypes.WinDLL("crypt32", use_last_error=True)
    action = library.CryptProtectData if protect else library.CryptUnprotectData
    action.argtypes = [ctypes.POINTER(Blob), ctypes.c_void_p, ctypes.c_void_p,
                       ctypes.c_void_p, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(Blob)]
    action.restype = wt.BOOL
    if not action(ctypes.byref(src), None, None, None, None, 1, ctypes.byref(dst)):
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        return ctypes.string_at(dst.ptr, dst.size)
    finally:
        ctypes.windll.kernel32.LocalFree(ctypes.c_void_p(dst.ptr))


class Vault:
    def __init__(self):
        base = os.environ['LOCALAPPDATA'] if sys.platform == 'win32' else os.getenv(
            'XDG_DATA_HOME', str(Path.home() / '.local/share'))
        # Keep both the original vault path and keyring lookup attributes across upgrades.
        self.file = Path(base) / 'lumen-mail' / 'profile.sealed'
        self.fernet = None

    def cipher(self):
        if self.fernet is None:
            from cryptography.fernet import Fernet
            attrs = ['application', 'lumen-mail', 'profile', 'primary']
            result = subprocess.run(['/usr/bin/secret-tool', 'lookup', *attrs],
                                    capture_output=True, timeout=90)
            key = result.stdout.strip()
            if not key and not self.file.exists():
                key = Fernet.generate_key()
                subprocess.run(['/usr/bin/secret-tool', 'store', '--label=Buddha Mail', *attrs],
                               input=key, capture_output=True, timeout=90, check=True)
            self.fernet = Fernet(key)
        return self.fernet

    def load(self):
        if not self.file.exists():
            return {}
        try:
            blob = self.file.read_bytes()
            data = dpapi(blob, False) if sys.platform == 'win32' else self.cipher().decrypt(blob)
            return json.loads(data)
        except Exception as e:
            raise RuntimeError('Unable to unlock Buddha Mail. Unlock your desktop keyring or sign in with the original OS user.') from e

    def save(self, payload):
        raw = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
        try:
            blob = dpapi(raw, True) if sys.platform == 'win32' else self.cipher().encrypt(raw)
            self.file.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            tmp = tempfile.NamedTemporaryFile(delete=False, dir=self.file.parent)
            try:
                with tmp:
                    tmp.write(blob)
                    tmp.flush()
                    os.fsync(tmp.fileno())
                os.replace(tmp.name, self.file)
            finally:
                Path(tmp.name).unlink(missing_ok=True)
        except Exception as e:
            raise RuntimeError('Could not save the encrypted profile. Check your desktop keyring and available storage.') from e


class TestVault:
    """Setup checks never open the real profile."""
    def load(self):
        return {}

    def save(self, payload):
        raise RuntimeError('Saving is disabled during setup checks.')
