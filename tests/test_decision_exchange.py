"""Exercise the actual JS, Python and Swift implementations via a synthetic IMAP folder."""
import base64
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'macOS' / 'src'))
import engine

ACCOUNT = 'sample@icloud.com'
DOMAIN = 'example.org'


class Folder:
    """No sockets, no SMTP and no real account. Append-only UID store with standard flags."""

    def __init__(self):
        self.raw = []
        self.offline = False

    def select(self, folder, readonly=True):
        if self.offline:
            raise OSError('Disconnected')
        assert isinstance(readonly,bool) and folder.strip('"') == 'Buddha Mail Decisions'
        return 'OK', [str(len(self.raw)).encode()]

    def append(self, folder, flags, when, data):
        assert folder.strip('"') == 'Buddha Mail Decisions'
        assert set(flags.strip('()').split()) == {r'\Draft', r'\Seen'}
        self.raw.append(data)
        return 'OK', [b'APPEND completed']

    def uid(self, op, *args):
        if op.upper() == 'SEARCH':
            return 'OK', [b' '.join(str(n + 1).encode() for n in range(len(self.raw)))]
        assert op.upper() == 'FETCH' and 'BODY.PEEK' in args[1].upper()
        items = []
        for uid in map(int, args[0].split(',')):
            data = self.raw[uid - 1]
            header = rb'%d (UID %d FLAGS (\Draft \Seen) BODY[]<0> {%d}' % (uid, uid, len(data))
            items.extend([(header, data), b')'])
        return 'OK', items


def run(command, **request):
    output = subprocess.check_output(command, cwd=ROOT, input=json.dumps(request).encode())
    return json.loads(output)


def desktop(previous=None, seed=None, action=None, records=None):
    return run(['node', 'tests/decision_exchange.js'], account=ACCOUNT, previous=previous,
               seed=seed or {}, action=action, domain=DOMAIN, records=records or [])


class Exchange(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.adapter = Path(work.name) / 'exchange'
        sources = ['MIME', 'MailClient', 'Models', 'Transport', 'HTMLDocument', 'SenderSync']
        files = [f'iOS/BuddhaMail/{name}.swift' for name in sources]
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library',
                        *files, 'tests/DecisionExchange.swift', '-o', cls.adapter], cwd=ROOT, check=True)

    def phone(self, messages=(), previous=None, seed=None, action=None, account=ACCOUNT):
        return run([self.adapter], account=account, previous=previous, seed=seed or {},
                   action=action, domain=DOMAIN,
                   messages=[base64.b64encode(m).decode() for m in messages])

    def test_existing_mac_approval_reaches_offline_phone_and_returns(self):
        folder = Folder()
        mac = desktop(seed={DOMAIN:'allowed', 'local.example':'pending'})
        self.assertEqual(len(mac['records']), 1)
        self.assertEqual(mac['records'][0]['ms'], 1)
        phone = self.phone(seed={DOMAIN:'pending'})
        self.assertEqual((phone['status'], phone['uploads']), ('pending', []))
        folder.offline = True
        with self.assertRaises(OSError):
            engine.sync_domains(folder, ACCOUNT, mac['records'])
        self.assertFalse(folder.raw)
        folder.offline = False
        engine.sync_domains(folder, ACCOUNT, mac['records'])
        self.assertEqual(len(folder.raw), 1)
        phone = self.phone(folder.raw, previous=phone['state'])
        self.assertEqual((phone['status'], phone['uploads'], phone['parsed']), ('allowed', [], 1))
        for choice in ['declined', 'pending', 'allowed']:
            # The phone changes the choice offline. On reconnect the older desktop state loses.
            queued = self.phone(previous=phone['state'], action=choice)
            phone = self.phone(folder.raw, previous=queued['state'])
            self.assertEqual(len(phone['uploads']), 1)
            data = base64.b64decode(phone['uploads'][0])
            self.assertEqual(engine.parse_decision(ACCOUNT, data)['decision'], choice)
            folder.raw.append(data)
            count = len(folder.raw)
            current = engine.sync_domains(folder, ACCOUNT, mac['records'])
            self.assertEqual(len(folder.raw), count)
            mac = desktop(previous=mac['state'], records=current['records'])
            self.assertEqual(mac['status'], choice)
            self.assertEqual(self.phone(folder.raw, previous=phone['state'])['uploads'], [])
        mac = desktop(previous=mac['state'], action='pending')
        engine.sync_domains(folder, ACCOUNT, mac['records'])
        self.assertEqual(self.phone(folder.raw, previous=phone['state'])['status'], 'pending')

    def test_reverse_migration_isolation_and_strict_parsing(self):
        phone = self.phone(seed={DOMAIN:'allowed'})
        data = base64.b64decode(phone['uploads'][0])
        record = engine.parse_decision(ACCOUNT, data)
        self.assertEqual(engine.decision_wire(ACCOUNT, record), data)
        self.assertEqual(desktop(seed={DOMAIN:'pending'}, records=[record])['status'], 'allowed')
        other = 'different@icloud.com'
        self.assertIsNone(engine.parse_decision(other, data))
        self.assertEqual(self.phone([data], account=other)['parsed'], 0)
        self.assertEqual(self.phone([data], account='SAMPLE@me.com')['parsed'], 1)
        for invalid in [b'Received: from example.net\r\n' + data, data.replace(b'allowed', b'declined'), data[:80]]:
            self.assertIsNone(engine.parse_decision(ACCOUNT, invalid))
            self.assertEqual(self.phone([invalid])['parsed'], 0)
        # Both pre-sync devices chose a different value with no reliable historical timestamp.
        old = desktop(seed={DOMAIN:'declined'})['records'][0]
        self.assertEqual(self.phone([engine.decision_wire(ACCOUNT, old)], previous=phone['state'])['status'], 'declined')


if __name__ == '__main__':
    unittest.main(verbosity=2)
