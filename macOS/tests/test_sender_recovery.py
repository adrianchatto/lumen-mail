"""Sender decision recovery with scripted IMAP responses only."""
import unittest
from unittest.mock import patch
from test_mail import DecisionMailbox, engine

class RecoveryTests(unittest.TestCase):
    account = 'fixture@icloud.com'
    record = dict(host='sample.invalid',decision='allowed',ms=1,id='0'*32)

    def setUp(self):
        self.im = DecisionMailbox()
        self.im.created = True

    def sync(self):
        with patch.object(engine, 'login', return_value=self.im) as login:
            value = engine.response(dict(user=self.account,password='unused',action='domainSync',records=[self.record]))
            login.assert_called_once_with(self.account,'unused','full',timeout=8)
            return value['result']

    def test_readback_must_confirm_the_new_choice(self):
        self.im.append = lambda *args: ('OK', [b'Success without a stored record'])
        self.assertEqual(self.sync(), {'senderSyncFailure':'verify'})

    def test_lost_draft_flag_never_grants_or_repeats_a_decision(self):
        self.im.rows.append((r'(\Seen)',engine.decision_wire(self.account,self.record)))
        self.assertEqual(self.sync(), {'senderSyncFailure':'verify'})
        self.assertEqual(len(self.im.rows),1)
        self.assertEqual(engine.sync_domains(self.im,self.account,[]), {'records':[]})

    def test_folder_created_between_examine_and_list(self):
        select = self.im.select
        count = []
        def raced(folder,readonly):
            count.append(readonly)
            if len(count)==1: return 'NO',[b'Missing']
            return select(folder,readonly)
        self.im.select = raced
        self.assertEqual(self.sync(), {'records':[self.record]})
        self.assertEqual(count, [True,True,False,True])

    def test_successful_zero_count_does_not_need_empty_search(self):
        self.im.uid = lambda *args: self.fail('Empty folder should skip SEARCH')
        self.assertEqual(engine.sync_domains(self.im,self.account,[]), {'records':[]})

    def test_transient_read_race_can_succeed_without_reappending(self):
        self.im.rows.append((r'(\Draft \Seen)',engine.decision_wire(self.account,self.record)))
        uid = self.im.uid
        missed = []
        def interrupted(op,*args):
            if op=='FETCH' and not missed:
                missed.append(True)
                return 'OK',[]
            return uid(op,*args)
        self.im.uid=interrupted
        self.assertEqual(self.sync(),{'records':[self.record]})
        self.assertEqual(len(self.im.rows),1)

    def test_connection_failure_and_rejection_are_sanitized(self):
        self.im.append = lambda *args: ('NO', [b'personal data should not be displayed'])
        self.assertEqual(self.sync(), {'senderSyncFailure':'write'})
        self.im.select = lambda *args,**kwargs: ('NO',[b'other data'])
        self.assertEqual(self.sync(), {'senderSyncFailure':'open'})

    def test_icloud_inventory_still_requires_draft_flag(self):
        self.im.rows.append((r'(\Seen)',engine.decision_wire(self.account,self.record)))
        uid=self.im.uid
        def limited(op,*args):
            if op=='SEARCH':
                if args==(None,'ALL'):return 'OK',[b'1']
                return 'BAD',[b'unsupported']
            return uid(op,*args)
        self.im.uid=limited
        self.assertEqual(self.sync(),{'senderSyncFailure':'verify'})

    def test_false_empty_search_does_not_authorize_another_write(self):
        self.im.rows.append((r'(\Draft \Seen)',engine.decision_wire(self.account,self.record)))
        self.im.uid=lambda *args: ('OK',[b''])
        self.assertEqual(self.sync(),{'senderSyncFailure':'read'})
        self.assertEqual(len(self.im.rows),1)

    def test_icloud_smaller_search_fails_but_inventory_finds_the_draft(self):
        self.im.rows.append((r'(\Draft \Seen)',engine.decision_wire(self.account,self.record)))
        uid=self.im.uid
        def icloud(op,*args):
            if op=='SEARCH' and 'SMALLER' in args:
                return 'OK',[b'']
            return uid(op,*args)
        self.im.uid=icloud
        self.assertEqual(self.sync(),{'records':[self.record]})
        self.assertEqual(len(self.im.rows),1)

    def test_rewritten_decision_is_neither_trusted_nor_repeated(self):
        altered=b'Other: value\r\n'+engine.decision_wire(self.account,self.record)
        self.im.rows.append((r'(\Draft \Seen)',altered))
        self.assertEqual(self.sync(),{'senderSyncFailure':'verify'})
        self.assertEqual(len(self.im.rows),1)

    def test_cloud_appends_one_crlf_to_every_draft_and_keeps_all_other_bytes(self):
        uid = self.im.uid
        def real_literal(op, *args):
            status, items = uid(op,*args)
            if op == 'FETCH':
                items = [(v[0].replace(b'{1}',b'{%d}' % len(v[1])),v[1]) if isinstance(v,tuple) else v for v in items]
            return status,items
        self.im.uid=real_literal
        wire=engine.decision_wire(self.account,self.record)
        self.im.rows=[(r'(\Draft \Seen)',wire+b'\r\n')]
        self.assertEqual(self.sync(), {'records':[self.record]})
        self.assertEqual(len(self.im.rows),1)
        self.assertEqual(engine.sync_domains(self.im,'different@icloud.com',[]),{'records':[]})
        for bad in [wire+b'\r\n\r\n',wire+b' X\r\n',b'Received: smtp\r\n'+wire+b'\r\n',
                    wire.replace(b'allowed',b'declined')+b'\r\n']:
            self.im.rows=[(r'(\Draft \Seen)',bad)]
            self.assertEqual(engine.sync_domains(self.im,self.account,[]),{'records':[]})
        self.im.rows=[(r'(\Seen)',wire+b'\r\n')]
        self.assertEqual(engine.sync_domains(self.im,self.account,[]),{'records':[]})


    def test_mismatched_literal_length_never_normalizes_a_draft(self):
        wire=engine.decision_wire(self.account,self.record)
        self.im.rows=[(r'(\Draft \Seen)',wire+b'\r\n')]
        self.assertEqual(engine.sync_domains(self.im,self.account,[]),{'records':[]})
        self.assertEqual(self.sync(),{'senderSyncFailure':'verify'})
        self.assertEqual(len(self.im.rows),1)
