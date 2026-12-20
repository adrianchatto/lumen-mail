"""Files cross the UI boundary only as opaque IDs and display metadata."""
import os
import re
import stat
import struct
import unicodedata
from pathlib import Path

MIB = 1024 * 1024
MAX_FILE = 25 * MIB
MAX_TOTAL = 100 * MIB
MAX_COUNT = 100
MAX_SEND = 14 * MIB


class DocumentError(Exception):
    pass


def display_name(value):
    name = str(value or '').replace('\\', '/').split('/')[-1]
    name = ''.join('_' if unicodedata.category(c).startswith('C') or c in '<>:"|?*' else c for c in name)
    name = name.strip(' .')
    if not name:
        return 'Attachment'
    if re.fullmatch(r'(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])', name.split('.')[0].rstrip()):
        name = '_' + name
    # Preserve the true final suffix even when the name is unusually long.
    if len(name) > 240:
        name = name[:100] + name[-140:]
    while len(name.encode('utf8')) > 240:
        name = name[:30] + name[31:]
    return name


def preview_type(name, data):
    """Only pass known document formats to in-process, non-executing viewers."""
    if len(data) > MAX_FILE:
        raise DocumentError('Preview supports files up to 25 MB. Use Save As instead.')
    ext = Path(name).suffix.lower()
    if ext == '.pdf' and re.match(rb'%PDF-(?:1\.[0-9]|2\.0)\b', data) and b'%%EOF' in data[-4096:]:
        return 'application/pdf'
    if ext == '.png' and data.startswith(b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR') and len(data) >= 33:
        width, height = struct.unpack('>II', data[16:24])
        if 0 < width * height <= 32_000_000:
            return 'image/png'
    if ext in ('.jpg', '.jpeg') and data.startswith(b'\xff\xd8\xff'):
        # Reject oversized rasters before handing them to either platform's decoder.
        offset = 2
        while offset + 9 < len(data) and data[offset] == 0xff:
            marker = data[offset + 1]
            if marker == 0xff:
                offset += 1
                continue
            length = int.from_bytes(data[offset + 2:offset + 4], 'big')
            if length < 2 or marker in (0xda, 0xd9):
                break
            if marker in (0xc0, 0xc1, 0xc2):
                height, width = struct.unpack('>HH', data[offset + 5:offset + 9])
                if 0 < width * height <= 32_000_000:
                    return 'image/jpeg'
                break
            offset += 2 + length
    if ext in ('.txt', '.md', '.csv') and len(data) <= 2 * MIB and b'\0' not in data:
        try:
            data.decode('utf-8-sig')
            return 'text/plain'
        except UnicodeError:
            pass
    raise DocumentError('Preview supports PDFs, PNG or JPEG images and UTF-8 text. Use Save As for other files.')


def read_local(path):
    try:
        if not isinstance(path, str) or not stat.S_ISREG(os.stat(path, follow_symlinks=False).st_mode):
            raise DocumentError('Choose a regular file to pin.')
        with open(path, 'rb') as source:
            return display_name(path), source.read(MAX_FILE + 1)
    except OSError as error:
        raise DocumentError('Unable to read the selected file. Choose it again.') from error


class PinnedFiles:
    """The index lives inside the encrypted profile. File bodies are encrypted separately."""
    def __init__(self, vault, profile, persist):
        self.vault = vault
        self.profile = profile
        self.persist = persist
        account = (profile.get('state') or {}).get('user')
        self.owner = account.casefold() if isinstance(account, str) else ''
        index = profile.get('filePins') or {}
        self.files = index.get('files', []) if self.owner and index.get('owner') == self.owner else []

    def lookup(self, pin_id):
        item = next((item for item in self.files if item['id'] == pin_id), None)
        if not item:
            raise DocumentError('This file is no longer pinned for this account.')
        return item

    def data(self, item):
        content = self.vault.read_pin(self.owner, item['id'])
        if len(content) != item['size']:
            raise DocumentError('The pinned file could not be verified.')
        return content

    def _save(self, files):
        self.persist(dict(self.profile, filePins={'owner': self.owner, 'files': files}))
        self.files = files

    def add(self, pairs, source):
        if not self.owner:
            raise DocumentError('Connect an iCloud account before pinning files.')
        total = sum(row['size'] for row in self.files)
        additions = []
        try:
            for name, data in pairs:
                if len(data) > MAX_FILE:
                    raise DocumentError('Each pinned file must be 25 MB or smaller.')
                total += len(data)
                if total > MAX_TOTAL or len(self.files) + len(additions) >= MAX_COUNT:
                    raise DocumentError('Pinned files are limited to 100 files and 100 MB. Unpin a file first.')
                item = {'id': os.urandom(16).hex(), 'name': display_name(name),
                        'size': len(data), 'source': source}
                self.vault.write_pin(self.owner, item['id'], data)
                additions.append(item)
            if additions:
                self._save(additions + self.files)
        except Exception:
            for item in additions:
                self.vault.remove_pin(self.owner, item['id'])
            raise
        return self.files

    def unpin(self, item):
        remaining = [row for row in self.files if row['id'] != item['id']]
        previous = self.files
        self._save(remaining)
        try:
            self.vault.remove_pin(self.owner, item['id'])
        except Exception:
            self._save(previous)
            raise
        return self.files
