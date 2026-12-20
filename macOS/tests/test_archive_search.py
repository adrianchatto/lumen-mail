"""Read-only iCloud Archive queries using an offline, scripted mailbox."""
import imaplib
import unittest
from unittest.mock import patch

from test_mail import Fake, engine


class Archive(Fake):
    def __init__(self, ids=b'51'):
        super().__init__(b'From: Jo <jo@example.test>\r\nSubject: Older mail\r\n\r\nOrchard Road')
        self.ids=ids
        self.literal=None
        self.searched=[]

    def list(self):
        return 'OK', [br'(\Archive) "/" "Old Messages"', br'(\Inbox) "/" "INBOX"']

    def uid(self,verb,*args):
        if verb=='SEARCH':
            self.searched.append((args,self.literal))
            return 'OK',[self.ids]
        return super().uid(verb,*args)


class ArchiveSearch(unittest.TestCase):
    def page(self,mailbox,term,**p):
        return engine.page(mailbox,engine.boxes(mailbox),dict(box='Archive',query=term,**p))

    def test_remote_body_match_opens_in_right_folder_without_marking_read(self):
        server=Archive()
        result=self.page(server,'Orchard Road')
        self.assertEqual(server.searched,[((None,'UNDELETED','TEXT','"Orchard Road"'),None)])
        self.assertEqual(server.selected,'"Old Messages"')
        self.assertTrue(server.readonly)
        row,=result['rows']
        self.assertEqual((row['box'],row['uid'],row['valid'],row['read']),('Archive',51,'31',False))
        with patch.object(engine,'login',return_value=server):
            opened=engine.request(dict(action='open',user='sample@icloud.com',password='test',
                                       box=row['box'],uid=row['uid'],valid=row['valid']))
        self.assertEqual(opened['body'],'Orchard Road')
        self.assertEqual(server.selected,'"Old Messages"')
        self.assertTrue(server.readonly)
        self.assertTrue(all(cmd=='FETCH' and ('BODY' not in arg or 'BODY.PEEK' in arg)
                            for cmd,_,arg in server.moves))

    def test_empty_results_do_not_fetch_or_modify_anything(self):
        server=Archive(b'')
        result=self.page(server,'missing')
        self.assertEqual((result['matched'],result['rows'],result['more']),(0,[],False))
        self.assertEqual(server.moves,[])

    def test_quotes_and_unicode_use_safe_single_terms(self):
        server=Archive(b'')
        self.page(server,'A "job" '+chr(92)+'X')
        self.assertEqual(server.searched[0][0][-1],r'"A \"job\" \\X"')
        self.page(server,'Zoë 東京')
        self.assertEqual(server.searched[-1],((None,'CHARSET','UTF-8','UNDELETED','TEXT'),'Zoë 東京'.encode()))
        self.assertIsNone(server.literal)
        for query in ['a\r\nb','abc\x00xyz','x'*201]:
            with self.assertRaises(engine.Problem):self.page(server,query)
        self.assertEqual(len(server.searched),2)

    def test_only_newest_unique_uids_are_fetched(self):
        server=Archive(b'51 22 50 1 51 12 25')
        result=self.page(server,'road',limit=2)
        self.assertEqual(server.moves[0][1],'50,51')
        self.assertEqual((result['cursor'],result['matched'],result['more']),(50,6,True))

    def test_invalid_response_is_not_reported_as_empty(self):
        for ids in [None,b'xxx',b'1 -1',b'0',b'4294967296']:
            with self.assertRaises(engine.Problem):self.page(Archive(ids),'Orchard')
        with self.assertRaises(engine.Problem):engine.page(Archive(),{'Inbox':'INBOX'},dict(box='Archive',query='x'))
        with patch.object(Archive,'uid',side_effect=imaplib.IMAP4.abort('closed')):
            server=Archive()
            with self.assertRaises(imaplib.IMAP4.abort):self.page(server,'café')
            self.assertIsNone(server.literal)
