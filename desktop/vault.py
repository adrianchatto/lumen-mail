"""Encrypted, per-user local profile. No secrets in the WebView or arguments."""
import ctypes
import hashlib
import json
import re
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

    def cipher(self, *, create=True):
        if self.fernet is None:
            from cryptography.fernet import Fernet
            attrs = ['application', 'lumen-mail', 'profile', 'primary']
            result = subprocess.run(['/usr/bin/secret-tool', 'lookup', *attrs],
                                    capture_output=True, timeout=90)
            key = result.stdout.strip()
            if not key and create and not self.file.exists():
                key = Fernet.generate_key()
                subprocess.run(['/usr/bin/secret-tool', 'store', '--label=Buddha Mail', *attrs],
                               input=key, capture_output=True, timeout=90, check=True)
            self.fernet = Fernet(key)
        return self.fernet

    def _pin_location(self, owner, pin_id):
        if not owner or not re.fullmatch(r'[a-f0-9]{32}', pin_id):
            raise RuntimeError('Invalid pinned file reference.')
        account = hashlib.sha256(owner.encode('utf8')).hexdigest()
        path = self.file.parent / 'pinned' / account / (pin_id + '.sealed')
        # Include both identifiers inside authenticated ciphertext to detect swapped files.
        return path, (account + '/' + pin_id + '/').encode('ascii')

    def write_pin(self, owner, pin_id, data):
        path, header = self._pin_location(owner, pin_id)
        try:
            path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            blob = dpapi(header + data, True) if sys.platform == 'win32' else self.cipher().encrypt(header + data)
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
                temp = Path(output.name)
                try:
                    output.write(blob)
                    output.flush()
                    os.fsync(output.fileno())
                except Exception:
                    output.close()
                    temp.unlink(missing_ok=True)
                    raise
            try:
                os.replace(temp, path)
            finally:
                temp.unlink(missing_ok=True)
        except Exception as error:
            raise RuntimeError('Could not protect the file. Check your keyring and available storage.') from error

    def read_pin(self, owner, pin_id):
        path, header = self._pin_location(owner, pin_id)
        try:
            blob = path.read_bytes()
            plain = dpapi(blob, False) if sys.platform == 'win32' else self.cipher().decrypt(blob)
            if not plain.startswith(header):
                raise ValueError()
            return plain[len(header):]
        except Exception as error:
            raise RuntimeError('Could not unlock this file. Check your keyring or pin a new copy.') from error

    def remove_pin(self, owner, pin_id):
        path, _ = self._pin_location(owner, pin_id)
        try:
            path.unlink(missing_ok=True)
        except OSError as error:
            raise RuntimeError('Could not remove the pinned file. Check storage permissions.') from error

    def load(self, *, read_only=False):
        if not self.file.exists():
            return {}
        try:
            blob = self.file.read_bytes()
            data = dpapi(blob, False) if sys.platform == 'win32' else self.cipher(create=not read_only).decrypt(blob)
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
