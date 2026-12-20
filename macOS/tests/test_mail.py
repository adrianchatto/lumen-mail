"""Offline regression tests. All transports use local fakes."""
import os,sys,unittest,email,email.policy,tempfile,base64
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
    def test_zen_preferences(self):
        folders={engine.ZEN_FOLDER:engine.ZEN_FOLDER}
        value='1-1790000000000-111111111111-3-30'
        self.assertIsNone(engine.zen_preferences(self.server,{}))
        self.assertEqual(engine.zen_preferences(self.server,folders,value),value)
        payload=self.server.copies[-1][-1]
        self.assertNotIn(USER.encode(),payload)
        self.server.fetch=lambda *_:('OK',[(rb'1 (FLAGS (\Draft \Seen)',payload)])
        self.assertEqual(engine.zen_preferences(self.server,folders),value)
        self.server.fetch=lambda *_:('OK',[(rb'1 (FLAGS (\Seen)',payload)])
        self.assertIsNone(engine.zen_preferences(self.server,folders))
        self.server.fetch=lambda *_:('OK',[(rb'1 (FLAGS (\Draft)',b'Received: outside\r\n'+payload)])
        self.assertIsNone(engine.zen_preferences(self.server,folders))
        with self.assertRaises(engine.Problem):engine.zen_preferences(self.server,folders,value+'\r\n')
        self.assertEqual(engine.display_boxes(folders),[])

    def test_zen_hand_off(self):
        m=engine.parse(self.server.raw,rb'1 (UID 51 FLAGS (\Seen $BuddhaDesk))','Inbox',51,'31',False)
        self.assertTrue(m['desk'])
        self.assertIn(self.p['mid'],m['replyIDs'])
        self.assertTrue(self.act('batch',op='desk',items=[dict(self.p,on=False)])['results'][0]['ok'])
        self.assertIn(('STORE','51','-FLAGS.SILENT','($BuddhaDesk)'),self.server.moves)
        self.assertFalse(self.act('batch',op='desk',items=[dict(self.p,valid='99',on=True)])['results'][0]['ok'])

    def test_shared_snooze_flags_round_trip(self):
        flags = {r'\Flagged', '$OtherApp'}
        calls = []
        previous = self.server.uid
        def uid(cmd, *args):
            calls.append((cmd, *args))
            if cmd == 'FETCH' and args[-1] == '(UID FLAGS)':
                return 'OK', [('1 (UID 51 FLAGS (' + ' '.join(flags) + '))').encode()]
            if cmd == 'STORE':
                names = set(args[-1][1:-1].split())
                if args[-2].startswith('+'): flags.update(names)
                else: flags.difference_update(names)
                return 'OK', [b'']
            return previous(cmd, *args)
        self.server.uid = uid
        until = int(engine.time.time()) + 3600
        item = dict(box='Inbox', uid=51, valid='31', wake=until)
        def snooze(**kwargs):
            return self.act('batch', op='snooze', items=[{**item, **kwargs}])['results'][0]
        saved = snooze()
        self.assertTrue(saved['ok'])
        self.assertTrue(saved['snoozeKeyword'].endswith('-'+str(until)))
        self.assertEqual(snooze(wake=until+200, onlyIfUnset=True)['snoozeKeyword'], saved['snoozeKeyword'])
        cleared = snooze(wake=0)
        self.assertTrue(cleared['snoozeKeyword'].endswith('-0'))
        self.assertEqual(flags, {r'\Flagged', '$OtherApp', cleared['snoozeKeyword']})
        self.assertEqual(snooze(onlyIfUnset=True)['snoozeKeyword'], cleared['snoozeKeyword'])
        self.assertTrue(all(call[0] != 'MOVE' for call in calls))
        self.assertEqual(len([call for call in calls if call[0]=='STORE']), 3)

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
    def test_mime_files_and_stale_indices(self):
        msg=email.message.EmailMessage()
        msg.set_content('Two attachments')
        msg.add_attachment(b'%PDF-1.7 synthetic',maintype='application',subtype='pdf')
        msg.add_attachment(b'hello',maintype='text',subtype='plain',filename='Notes.txt')
        self.server.raw=msg.as_bytes()
        files=self.act('open')['files']
        self.assertEqual([f['index'] for f in files],[0,1])
        self.assertEqual(files[0]['name'],'Attachment.pdf')
        self.assertEqual(self.act('file',index=0)['type'],'application/pdf')
        self.assertEqual(base64.b64decode(self.act('file',index=1)['data']),b'hello')
        for index in [None,-1,True,2,'1']:
            with self.assertRaises(engine.Problem):self.act('file',index=index)
    def test_pinned_attachments(self):
        pin=dict(name='Notes.pdf',data=base64.b64encode(b'%PDF-1.7 synthetic').decode())
        msg,_=engine.compose(USER,{**self.p,'pinnedAttachments':[pin]})
        [(info,blob)]=engine.rawparts(msg)
        self.assertEqual(info['name'],pin['name'])
        self.assertEqual(info['type'],'application/pdf')
        self.assertEqual(blob,base64.b64decode(pin['data']))
        for invalid in [{**pin,'data':'*'},{**pin,'name':'../escape.pdf'},{**pin,'name':'bad\r\n.pdf'}]:
            with self.assertRaises(engine.Problem):engine.compose(USER,{**self.p,'pinnedAttachments':[invalid]})
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/'Too large.txt'
            path.write_bytes(b'x'*18)
            with patch.object(engine.base64,'b64decode',return_value=b'x'*(14*1024*1024)):
                with self.assertRaisesRegex(engine.Problem,'14 MB'):
                    engine.compose(USER,{**self.p,'paths':[str(path)],'pinnedAttachments':[pin]})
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
    def test_full_mime_with_formatting_and_cid(self):
        msg=email.message.EmailMessage()
        msg['From']='Newsletter <newsletter@example.org>'
        msg['Message-ID']='<newsletter@example.org>'
        msg.set_content('Plain receipt for 12 GBP')
        msg.add_alternative('''<html><head><style>
        @import url(https://example.invalid/font.css);
        .offer {color: #17335c; background-image: url(https://example.invalid/pixel);}
        @media only screen and (max-width: 500px) { .offer {font-size: 18px} }
        </style></head><body><table width="600"><tr><td class="offer">Receipt</td></tr></table>
        <a href="https://example.org/receipt" style="background-color:#112233;padding:8px">View receipt</a>
        <img src="cid:logo%40example.org" width="50"><img src="https://example.invalid/photo.png">
        <img src="http://example.invalid/photo.png"><img srcset="https://example.invalid/pixel 1x">
        </body></html>''',subtype='html')
        png=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4mm4EAAOzAX84CMP0AAAAAElFTkSuQmCC')
        msg.get_payload()[-1].add_related(png,maintype='image',subtype='png',cid='<logo@example.org>')
        msg.add_attachment(b'fixture',maintype='application',subtype='octet-stream',filename='receipt.bin')
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/'receipt.eml'
            path.write_bytes(msg.as_bytes())
            self.server.raw=path.read_bytes()
        preview=self.act('page',limit=1)['rows'][0]
        self.assertEqual(preview['body'],'Plain receipt for 12 GBP')
        self.assertTrue(preview['htmlAvailable'])
        self.assertNotIn('rich',preview)
        full=self.act('open')
        self.assertFalse(full['read'])
        self.assertEqual(full['body'],preview['body'])
        self.assertEqual(full['files'][0]['name'],'receipt.bin')
        self.assertTrue(all(cmd[0]!='STORE' for cmd in self.server.moves))
        self.assertIn('BODY.PEEK[]',self.server.moves[-1][-1])
        rich=full['rich']
        self.assertIn('<table width="600">',rich['body'])
        self.assertIn('data-mail-link="https://example.org/receipt"',rich['body'])
        self.assertIn('data-mail-cid="0"',rich['body'])
        self.assertEqual(rich['embedded'],['data:image/png;base64,'+base64.b64encode(png).decode()])
        self.assertEqual(rich['remote'],['https://example.invalid/photo.png'])
        self.assertNotIn('https://example.invalid',rich['body']+rich['css'])
        self.assertIn('.offer{color:#17335c}',rich['css'])
        self.assertIn('font-size:18px',rich['css'])

    def test_untrusted_and_incomplete_html(self):
        raw=b'''From: Test <test@example.org>
Content-Type: text/html; charset=x-unknown

<head><meta http-equiv="refresh" content="0;url=https://example.invalid/"><base href="https://example.invalid/"></head>
<p>Still readable</p><script>test marker</script><iframe src="https://example.invalid"></iframe>
<form action="https://example.invalid/"><input name="address"><p>Form text</p></form>
<svg><image href="https://example.invalid/pixel"/></svg>
<img src="file:///fixture" onload="fixture" style="background:url(https://example.invalid/pixel);width:20px">
<a href="file:///fixture">File link</a><a href="https://user@example.invalid/">User info</a>
<img src="cid:missing"><table><td>Unclosed
'''
        parsed=engine.parse(raw,b'', 'Inbox',1,'31')
        rich=parsed['rich']
        self.assertIn('Still readable',parsed['body'])
        self.assertIn('Form text',rich['body'])
        self.assertIn('width:20px',rich['body'])
        for forbidden in ('<form','<input','<script','<svg','<iframe','<base','http-equiv','onload','data-mail-link','url(','file:'):
            self.assertNotIn(forbidden,rich['body'])
        self.assertEqual(rich['embedded'],[])
        self.assertEqual(rich['remote'],[])
        partial=engine.parse(raw[:185],b'', 'Inbox',1,'31',partial=True)
        self.assertTrue(partial['partial'])
        self.assertNotIn('rich',partial)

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
        conn.login.assert_called_once_with(USER,self.p['password'])
        addr,recipients,data=conn.sendmail.call_args.args
        m=email.message_from_bytes(data,policy=email.policy.default)
        self.assertEqual(recipients,['jo@example.com','cc@example.net','blind@example.net'])
        self.assertIsNone(m.get('Bcc'));self.assertEqual(m['In-Reply-To'],self.p['mid'])
        self.assertEqual(addr,USER);self.assertEqual(self.server.copies[0][-1],data)
        conn.sendmail.return_value={'cc@example.net':(500,b'bad')}
        self.assertIn('cc@example.net',self.act('send')['warning'])
class LoginStatusTests(unittest.TestCase):
    def check_failure(self, fault, expected, stage='login'):
        session=unittest.mock.Mock(state='NONAUTH')
        transport=unittest.mock.Mock(return_value=session)
        if stage=='connect':
            transport.side_effect=fault
        elif stage=='mailbox':
            def authenticated(*_):
                session.state='AUTH'
            session.login.side_effect=authenticated
            session.capability.side_effect=fault
        else:
            session.login.side_effect=fault
        with patch.object(engine.imaplib,'IMAP4_SSL',transport):
            result=engine.response({'action':'page','user':'example@icloud.com','password':'synthetic-secret','box':'Inbox'})
        self.assertEqual(result,{'code':expected,'phase':stage,'error':engine.IMAP_MESSAGES[expected]})
        self.assertEqual(transport.call_count,1)
        if stage=='connect':
            session.login.assert_not_called()
        else:
            session.login.assert_called_once_with('example@icloud.com','synthetic-secret')
            session.shutdown.assert_called_once_with()
        session.list.assert_not_called()

    def test_refresh_uses_one_selected_imap_username(self):
        for mode,expected in [(None,'example@icloud.com'),('full','example@icloud.com'),('short','example')]:
            with self.subTest(mode=mode):
                server=Fake(b'Subject: Synthetic receipt\n\nText')
                server.login=unittest.mock.Mock()
                server.capability=unittest.mock.Mock(return_value=('OK',[b'IMAP4REV1 UIDPLUS']))
                data={'action':'page','user':'example@icloud.com','password':'synthetic-secret','box':'Inbox'}
                if mode is not None:data['imapUsernameMode']=mode
                with patch.object(engine.imaplib,'IMAP4_SSL',return_value=server):
                    result=engine.response(data)
                server.login.assert_called_once_with(expected,'synthetic-secret')
                self.assertTrue(server.readonly)
                self.assertEqual(result['result']['rows'][0]['subject'],'Synthetic receipt')
                self.assertFalse(any(call[0]=='STORE' for call in server.moves))

    def test_explicit_rejection_and_expiry(self):
        self.check_failure(engine.imaplib.IMAP4.error('[AUTHENTICATIONFAILED] synthetic-secret'),'auth-rejected')
        self.check_failure(engine.imaplib.IMAP4.error('Authentication failed.'),'auth-rejected')
        self.check_failure(engine.imaplib.IMAP4.error('[EXPIRED] example@icloud.com'),'password-expired')

    def test_throttling_and_unavailability(self):
        self.check_failure(engine.imaplib.IMAP4.abort('command: LOGIN => [LIMIT] synthetic-secret'),'imap-throttled')
        self.check_failure(engine.imaplib.IMAP4.error('Too many login attempts from fixture'),'imap-throttled')
        self.check_failure(engine.imaplib.IMAP4.error('[UNAVAILABLE] temporary failure'),'imap-unavailable')
        self.check_failure(engine.imaplib.IMAP4.error('invalid greeting: * BYE [UNAVAILABLE] internal text'),'imap-unavailable','connect')

    def test_dropped_connection_and_transport(self):
        self.check_failure(engine.imaplib.IMAP4.abort('command: LOGIN => socket error: EOF'),'imap-session-lost')
        self.check_failure(TimeoutError('synthetic-secret'),'imap-session-lost')
        self.check_failure(OSError('example@icloud.com'),'imap-connect-failed','connect')

    def test_unrelated_and_post_authentication_imap_errors(self):
        self.check_failure(engine.imaplib.IMAP4.error("LOGIN command error: BAD [b'synthetic-secret']"),'imap-protocol-error')
        self.check_failure(engine.imaplib.IMAP4.error('LOGIN failed: unclassified'),'imap-protocol-error')
        self.check_failure(engine.imaplib.IMAP4.abort('session ended after login'),'imap-session-lost','mailbox')
        self.check_failure(engine.imaplib.IMAP4.error('[AUTHENTICATIONFAILED] unexpected after login'),'imap-protocol-error','mailbox')

class DecisionMailbox:
    """Minimal IMAP server for two independently cached clients. Never logs in."""
    folder = '"Buddha Mail Decisions"'
    def __init__(self):
        self.created = False
        self.rows = []
        self.missing = False
        self.interrupt = False

    def select(self, folder, readonly):
        assert folder == self.folder and isinstance(readonly,bool)
        return ('OK',[str(len(self.rows)).encode()]) if self.created else ('NO',[b'not found'])

    def list(self,*args):
        if args:
            assert args == ('""',self.folder)
        entries = [b'() "/" "Buddha Mail Decisions"'] if self.created else []
        return 'OK', (entries or [None]) if args else entries+[b'() "/" "Projects"']

    def create(self,folder):
        assert folder == self.folder and not self.created
        self.created = True
        return 'OK',[]

    def uid(self,op,*args):
        if op == 'SEARCH':
            assert args == (None,'ALL')
            return 'OK',[b' '.join(str(i+1).encode() for i in range(len(self.rows)))]
        assert op == 'FETCH' and args[1] == '(UID FLAGS BODY.PEEK[]<0.2048>)'
        block = []
        for identity in args[0].split(','):
            if self.missing:continue
            flags,raw = self.rows[int(identity)-1]
            block += [((identity+' (UID '+identity+' FLAGS '+flags+' BODY[]<0> {1}').encode(),raw),b')']
        return 'OK',block

    def append(self,folder,flags,date,wire):
        assert folder == self.folder and flags == r'(\Draft \Seen)' and date is None
        self.rows.append((flags,wire))
        if self.interrupt:
            self.interrupt = False
            raise OSError('connection dropped after storing the message')
        return 'OK',[]

    def logout(self):pass

class DecisionTests(unittest.TestCase):
    def setUp(self):
        self.folder = DecisionMailbox()
        self.user = 'sample@icloud.com'
        self.old = dict(host='example.org',decision='allowed',ms=1,id='0'*32)
        self.new = dict(self.old,decision='declined',ms=1710000000159,id='7'*32)

    def sync(self,records,user=None):
        with patch.object(engine,'login',return_value=self.folder):
            return engine.request(dict(user=user or self.user,password='fixture',action='domainSync',records=records))['records']

    def test_legacy_mac_to_phone_and_offline_reconnect(self):
        self.assertEqual(self.sync([]),[])
        self.assertFalse(self.folder.created)
        self.assertEqual(self.sync([self.old,self.old]),[self.old])
        self.assertEqual(self.sync([],'SAMPLE@me.com'),[self.old])
        self.assertEqual(len(self.folder.rows),1)
        self.assertEqual(self.sync([self.new]),[self.new])
        self.assertEqual(self.sync([self.old]),[self.new])
        self.assertEqual(len(self.folder.rows),2)
        again = dict(self.new,decision='pending',ms=self.new['ms']+1,id='a'*32)
        self.assertEqual(self.sync([again]),[again])
        self.assertEqual(self.sync([self.old]),[again])
        self.assertEqual(self.sync([self.new]),[again])
        self.assertEqual(len(self.folder.rows),3)
        self.assertEqual(self.sync([],'other@icloud.com'),[])
        self.assertEqual(engine.display_boxes(engine.boxes(self.folder)),['Projects','Inbox'])
        with self.assertRaises(engine.Problem):
            engine.select(self.folder,engine.boxes(self.folder),engine.DECISION_BOX)

    def test_stable_transaction_ids_and_partial_fetch_fail_closed(self):
        self.folder.interrupt = True
        with self.assertRaises(OSError):self.sync([self.new])
        self.assertEqual(self.sync([self.new]),[self.new])
        self.assertEqual(len(self.folder.rows),1)
        self.folder.missing = True
        with self.assertRaises(engine.Problem):self.sync([dict(self.new,ms=self.new['ms']+1)])
        self.assertEqual(len(self.folder.rows),1)

    def test_conflicting_devices_converge_in_either_order(self):
        conflict = dict(self.new,id='a'*32,decision='allowed')
        for pair in ([self.new,conflict],[conflict,self.new]):
            self.folder = DecisionMailbox()
            self.assertEqual(self.sync(pair),[conflict])
            self.assertEqual(self.sync([self.new]),[conflict])
        self.folder = DecisionMailbox()
        declined = dict(self.old,decision='declined')
        self.assertEqual(self.sync([self.old,declined]),[declined])

    def test_exact_cross_platform_wire_rejects_external_mail_and_malformed_records(self):
        raw = engine.decision_wire(self.user,self.old)
        self.assertIn(b'<c1d2fd01e23c57bbe6ce307b0f0cce50f52e30d78875a46dedefa4401c4af46f@buddhamail.invalid>',raw)
        self.assertEqual(engine.parse_decision('Sample@mac.com',raw),self.old)
        self.assertIsNone(engine.parse_decision('someone@icloud.com',raw))
        self.folder.created = True
        self.folder.rows = [(r'(\Seen)',raw),(r'(\Draft \Deleted)',raw)]
        for bad in (b'Received: delivery\r\n'+raw,raw+b'\r\n',raw+b'\r\n\r\n',raw.replace(b'allowed',b'declined'),b'\xff'*2048):
            self.assertIsNone(engine.parse_decision(self.user,bad))
            self.folder.rows.append((r'(\Draft \Seen)',bad))
        self.assertEqual(self.sync([]),[])
        for bad in (dict(self.old,decision='pending'),dict(self.old,ms=True),
                    dict(self.new,ms=10**14),dict(self.old,host='not/a.host'),dict(self.old,host='../x'),
                    dict(self.old,id='injected'),dict(self.old,email='private fixture')):
            with self.assertRaises(engine.Problem):self.sync([bad])

if __name__=='__main__':unittest.main()
