from pathlib import Path
import sys, unittest
from unittest.mock import Mock, patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'src'))
import engine

class PinTests(unittest.TestCase):
    def test_pin_flags_and_read_back(self):
        for on in (True, False):
            server=Mock()
            flags=b'\\Seen \\Flagged' if on else b'\\Seen'
            server.uid.side_effect=[('OK',[None]),('OK',[b'1 (UID 73 FLAGS ('+flags+b'))'])]
            self.assertTrue(engine.modify(server,{},dict(uid=73,action='star',on=on))['ok'])
            self.assertEqual(server.uid.call_args_list[0].args,('STORE','73',('+' if on else '-')+'FLAGS.SILENT','(\\Flagged)'))

    def test_wrong_uid_or_flag_never_acknowledged(self):
        for line in (None,b'1 (UID 73 FLAGS ())',b'1 (UID 731 FLAGS (\\Flagged))'):
            server=Mock()
            server.uid.side_effect=[('OK',[None]),('OK',[line])]
            with self.assertRaises(engine.Problem):
                engine.modify(server,{},dict(uid=73,action='star',on=True))

    def test_old_pin_returned_outside_inbox_page(self):
        server=Mock()
        server.uid.side_effect=[('OK',[b'1 2 3 4 5']),('OK',[b'1 5'])]
        def read(im,box,ids,valid):
            return [dict(uid=i) for i in ids]
        with patch.object(engine,'select',return_value=(5,'19')),patch.object(engine,'read_batch',side_effect=read):
            page=engine.page(server,{},dict(box='Inbox',limit=2))
        self.assertEqual([r['uid'] for r in page['rows']],[5,4,1])
        self.assertEqual(page['cursor'],4)
