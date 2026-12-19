"""Offline regression tests. All transports use local fakes."""
import os,sys,unittest,email,email.policy,tempfile
from unittest.mock import patch
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'src'))
import engine
USER='person@icloud.com'
class Fake:
    def __init__(self,raw=b''):
        self.moves=[];self.raw=raw;self.copies=[];self.capabilities=('MOVE','UIDPLUS')
    def list(self):
        return 'OK',[b'(\\HasNoChildren) "/" "INBOX"',b'(\\Sent) "/" "Sent Messages"',b'(\\Archive) "/" "Archive"',b'(\\Trash) "/" "Trash"']
    def select(self,name,readonly=True):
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
        self.assertEqual(page['cursor'],51);self.assertTrue(page['more'])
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
