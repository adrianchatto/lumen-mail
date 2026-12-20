"""Offline regression tests. All transports use local fakes."""
import os,sys,unittest,email,email.policy,tempfile
from unittest.mock import patch
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'src'))
import engine
USER='person@icloud.com'
class Fake:
    def __init__(self,raw=b''):
        self.moves=[];self.raw=raw;self.copies=[];self.capabilities=('MOVE','UIDPLUS');self.selects=0
    def list(self):
        return 'OK',[b'(\\HasNoChildren) "/" "INBOX"',b'(\\Sent) "/" "Sent Messages"',b'(\\Archive) "/" "Archive"',b'(\\Trash) "/" "Trash"']
    def select(self,name,readonly=True):
        self.selects+=1
        self.selected=name;self.readonly=readonly
        return 'OK',[b'1']
    def response(self,k):return k,[b'31']
    def uid(self,cmd,*args):
        self.moves.append((cmd,*args))
        if cmd=='SEARCH':return 'OK',[b'' if 'Message-ID' in args else b'20 51']
        if cmd=='FETCH':
            h=('1 (UID 51 FLAGS (\\Flagged) RFC822.SIZE %s'%len(self.raw)).encode()
            if 'PEEK' in args[-1]:return 'OK',[(h,self.raw),b')']
            return 'OK',[h+b')']
        if cmd in ('STORE','MOVE','COPY','EXPUNGE'):return 'OK',[b'']
        raise AssertionError(cmd)
    def append(self,*a):self.copies.append(a);return 'OK',[b'']
    def logout(self):return 'OK',[]
class Tests(unittest.TestCase):
    def setUp(self):
        self.p=dict(user=USER,password='test',to='Jo Test <jo@example.com>',cc='cc@example.net',bcc='blind@example.net',
                    mid='<id@foo.com>',body='Hello, Jo!\nThanks, Alex',subject='Re: Hello ☀',box='Inbox',uid=51,valid='31')
        msg,_=engine.compose(USER,self.p)
        self.server=Fake(msg.as_bytes())
        f=patch.object(engine,'login',return_value=self.server);f.start();self.addCleanup(f.stop)
    def act(self,a,**p):return engine.request({**self.p,'action':a,**p})
    def test_preview(self):
        page=self.act('page',limit=1)
        self.assertEqual(page['cursor'],51);self.assertTrue(page['more']);self.assertEqual(page['matched'],2)
        self.assertIn('BODY.PEEK',self.server.moves[-1][-1])
        self.assertTrue(self.server.readonly)
        m=page['rows'][0];self.assertFalse(m['read']);self.assertTrue(m['flagged'])
        self.assertEqual(m['subject'],self.p['subject'])
        self.assertEqual(m['body'],self.p['body'])
        self.assertEqual(self.act('open')['uid'],51)
    def test_attachments(self):
        with tempfile.TemporaryDirectory() as t:
            path=Path(t)/'Hello world.txt';path.write_text('text')
            msg,_=engine.compose(USER,{**self.p,'paths':[str(path)]})
        self.server.raw=msg.as_bytes()
        self.assertEqual(self.act('open')['files'][0]['name'],path.name)
        self.assertEqual(self.act('file',index=0)['data'],'dGV4dA==')
    def test_read_archive(self):
        self.act('read',on=True);self.assertEqual(self.server.moves[-1],('STORE','51','+FLAGS.SILENT','(\\Seen)'))
        self.act('move',target='Archive');self.assertEqual(self.server.moves[-1],('MOVE','51','"Archive"'))
        self.assertFalse(self.server.readonly)
        self.server.capabilities=('UIDPLUS',);self.act('move',target='Trash')
        self.assertEqual(self.server.moves[-3:], [('COPY','51','"Trash"'),('STORE','51','+FLAGS.SILENT','(\\Deleted)'),('EXPUNGE','51')])
        self.server.capabilities=()
        with self.assertRaises(engine.Problem):self.act('move',target='Trash')
    def test_selectable_hierarchy_names(self):
        self.server.list=lambda:('OK',[b'(\\HasNoChildren) "/" "INBOX"',b'(\\HasChildren) "/" "Projects"',b'(\\HasNoChildren) "/" "Projects/&ZeVnLIqe-"',b'(\\Archive) "/" "Archive"'])
        found=engine.boxes(self.server)
        self.assertEqual(found['Projects/日本語'],'Projects/&ZeVnLIqe-')
        self.assertEqual(engine.decode_mailbox(b'Projects/&ZeVnLIqe-'),'Projects/日本語')
        self.assertEqual(engine.display_boxes(found),['Inbox','Projects','Projects/日本語','Archive'])
    def test_batch_order_and_validity(self):
        result=self.act('batch',op='read',on=True,items=[
            {'box':'Inbox','uid':51,'valid':'31'},
            {'box':'Inbox','uid':52,'valid':'12'},
            {'box':'Inbox','uid':51,'valid':'31'}])
        self.assertEqual([r['ok'] for r in result['results']],[True,False,True])
        self.assertEqual([x[1] for x in self.server.moves if x[0]=='STORE'],['51','51'])
        # Always reselect after a failed validation, even if the previous folder matches.
        self.assertEqual(self.server.selects,3)
    def test_batch_archive_and_read_flag(self):
        result=self.act('batch',op='move',target='Archive',items=[{'box':'Inbox','uid':51,'valid':'31'}]*2)
        self.assertEqual(self.server.selects,1)
        self.assertTrue(all(r['ok'] for r in result['results']))
        self.assertEqual([x[0] for x in self.server.moves],['FETCH','STORE','MOVE']*2)
        self.assertEqual(self.server.moves[1][2],'+FLAGS.SILENT')
    def test_batch_archive_failure_restores_unread(self):
        original=self.server.uid
        def fail_move(cmd,*args):
            if cmd=='MOVE':return 'NO',[b'failure']
            return original(cmd,*args)
        self.server.uid=fail_move
        result=self.act('batch',op='move',target='Archive',items=[{'box':'Inbox','uid':51,'valid':'31'}])
        self.assertFalse(result['results'][0]['ok'])
        self.assertEqual([x[2] for x in self.server.moves if x[0]=='STORE'],['+FLAGS.SILENT','-FLAGS.SILENT'])
    def test_batch_rejects_missing_identity_before_uid_commands(self):
        result=self.act('batch',op='read',on=True,items=[
            {'box':'Inbox','uid':0,'valid':'31'},
            {'box':'Inbox','uid':51},
            {'box':'missing','uid':51,'valid':'31'}])
        self.assertEqual([x['ok'] for x in result['results']],[False,False,False])
        self.assertFalse(any(x[0] in ('FETCH','STORE','MOVE','COPY','EXPUNGE') for x in self.server.moves))
    def test_batch_move_marks_archive_by_default_only(self):
        result=self.act('batch',op='move',items=[{'box':'Inbox','uid':51,'valid':'31'}],target='Trash')
        self.assertTrue(result['results'][0]['ok'])
        self.assertFalse(any(x[0]=='STORE' for x in self.server.moves))
    @patch.object(engine.smtplib,'SMTP')
    def test_selected_from_address(self,fake):
        fake.return_value.sendmail.return_value={}
        self.act('send',fromAddress='alias@example.com')
        addr,_,data=fake.return_value.sendmail.call_args.args
        self.assertEqual(addr,'alias@example.com')
        self.assertEqual(email.message_from_bytes(data)['From'],'alias@example.com')
        with self.assertRaises(engine.Problem):engine.compose(USER,{**self.p,'fromAddress':'alias@example.com\nBcc: evil@example.com'})
    def test_stale(self):
        with self.assertRaises(engine.Problem):self.act('move',target='Trash',valid='12')
        self.assertFalse(self.server.moves)
    def test_unsafe(self):
        text,links=engine.content('<head>junk</head><style>tracking</style><p>Dear Alex</p><img src=x><script>alert()</script><a href="javascript:bad">test</a><a href="https://example.com">Details</a>',True)
        self.assertIn('Dear Alex',text);self.assertNotIn('junk',text);self.assertNotIn('alert',text)
        self.assertEqual([i['host'] for i in links],['example.com'])
        with self.assertRaises(engine.Problem):engine.compose(USER,{**self.p,'cc':'real@example.org\nBcc: bad@example.com'})
    @patch.object(engine.smtplib,'SMTP')
    def test_delivery(self,fake):
        conn=fake.return_value;conn.sendmail.return_value={}
        self.assertTrue(self.act('send')['ok'])
        conn.starttls.assert_called_once_with(context=engine.CTX)
        addr,recipients,data=conn.sendmail.call_args.args
        m=email.message_from_bytes(data,policy=email.policy.default)
        self.assertEqual(recipients,['jo@example.com','cc@example.net','blind@example.net'])
        self.assertIsNone(m.get('Bcc'));self.assertEqual(m['In-Reply-To'],self.p['mid'])
        self.assertEqual(addr,USER);self.assertEqual(self.server.copies[0][-1],data)
        conn.sendmail.return_value={'cc@example.net':(500,b'bad')}
        self.assertIn('cc@example.net',self.act('send')['warning'])
if __name__=='__main__':unittest.main()
