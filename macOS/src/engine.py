"""Buddha Mail's single-request mail worker. The app supplies credentials via a private pipe."""
import base64, datetime, email, email.policy, email.utils, hashlib, html.parser
import imaplib, json, mimetypes, os, re, smtplib, socket, ssl, sys, time
from email.message import EmailMessage
from pathlib import Path
from urllib.parse import urlparse

# Isolated Python omits the worker script directory. Only bundle-local modules belong here.
if __name__ == "__main__":
    sys.path.append(str(Path(__file__).resolve().parent))
from mail_html import format_message, web_url

CTX = ssl.create_default_context()
MAILBOXES = {'Inbox':'INBOX', 'Sent':'Sent Messages', 'Archive':'Archive', 'Trash':'Deleted Messages', 'Junk':'Junk', 'Drafts':'Drafts'}
MAX_MESSAGE = 34*1024*1024
DECISION_BOX = 'Buddha Mail Decisions'
class Problem(Exception): pass

IMAP_MESSAGES = {
    'auth-rejected': 'iCloud rejected the saved sign-in.',
    'password-expired': 'iCloud reported that the app-specific password expired.',
    'imap-throttled': 'iCloud is limiting sign-in attempts.',
    'imap-unavailable': 'The iCloud mail server reported that it is temporarily unavailable.',
    'imap-session-lost': 'The connection to iCloud ended during the mail request.',
    'imap-connect-failed': 'Buddha Mail could not establish a secure connection to iCloud Mail.',
    'imap-protocol-error': 'iCloud returned an unexpected IMAP response.',
}

class ConnectionProblem(Problem):
    def __init__(self, code, phase):
        self.code = code
        self.phase = phase
        super().__init__(IMAP_MESSAGES[code])

def imap_problem(error, phase):
    # imaplib decorates some protocol errors. Only classify a leading response
    # code or known message prefix. The worker sends only fixed messages.
    text = str(error)[:1000]
    text = re.sub(r"""^(?:command: [A-Z_-]+ => |invalid greeting: \* (?:BYE|NO|BAD) |[A-Z_-]+ command error: BAD \[b['"])""", '', text)
    token = re.match(r'^\[([A-Z][A-Z0-9-]*)(?: [^\]]*)?\]', text, re.I)
    token, text = (token[1].upper() if token else ''), text.casefold()
    if token in ('THROTTLED', 'RATELIMIT', 'RATE-LIMIT', 'TOOMANYCONNECTIONS') or (
        phase != 'mailbox' and (token == 'LIMIT' or text.startswith((
            'too many connections', 'too many login attempts', 'rate limit exceeded', 'login rate limit exceeded'
        )))
    ):
        code = 'imap-throttled'
    elif token in ('UNAVAILABLE', 'TEMPFAIL') or text.startswith((
        'server unavailable', 'service unavailable', 'temporarily unavailable'
    )):
        code = 'imap-unavailable'
    elif phase == 'login' and token == 'EXPIRED':
        code = 'password-expired'
    elif phase == 'login' and (token == 'AUTHENTICATIONFAILED' or (
        not token and not isinstance(error, imaplib.IMAP4.abort) and
        re.match(r'^(?:authentication failed|invalid credentials|invalid login credentials)(?:[.!]|$)', text)
    )):
        code = 'auth-rejected'
    elif isinstance(error, imaplib.IMAP4.abort) or (phase != 'connect' and isinstance(error, OSError)):
        code = 'imap-session-lost'
    elif isinstance(error, OSError):
        code = 'imap-connect-failed'
    else:
        code = 'imap-protocol-error'
    return ConnectionProblem(code, phase)

safe_url = web_url

class Reader(html.parser.HTMLParser):
    """Produce text and explicit links. Never render a sender's HTML in the app."""
    blocks=set('p div li hr blockquote tr table h1 h2 h3 h4 h5 h6 section article header footer pre br'.split())
    void=set('area base br col embed hr img input link meta param source track wbr'.split())
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out=[]; self.hidden=[]; self.links=[]; self.anchor=None; self.pre=0
    def handle_starttag(self,t,attrs):
        a=dict(attrs)
        if self.hidden:
            if t not in self.void and t==self.hidden[-1]:self.hidden.append(t)
            return
        style=(a.get('style') or '').replace(' ','').lower()
        if t in ('script','style','svg','head','template','iframe','title','object','noscript') or 'hidden' in a or 'display:none' in style or 'visibility:hidden' in style:
            if t not in self.void:self.hidden.append(t)
            return
        if t=='pre':self.pre+=1
        if t in self.blocks:self.out.append('\n\n' if t in ('p','h1','h2','h3') else '\n')
        if t in ('td','th'):self.out.append(' ')
        if t=='li':self.out.append('• ')
        if t=='a' and safe_url(a.get('href') or ''):self.anchor=(len(self.out),a['href'])
        if t=='img' and a.get('alt') and len(a['alt'])<160:self.out.append(' '+a['alt']+' ')
    def handle_endtag(self,t):
        if self.hidden:
            if t==self.hidden[-1]:self.hidden.pop()
            return
        if t=='a' and self.anchor:
            i,url=self.anchor
            label=' '.join(''.join(self.out[i:]).split())
            if label and len(url)<6000 and len(self.links)<40 and url not in [v['url'] for v in self.links]:
                self.links.append({'title':label[:100],'url':url,'host':urlparse(url).hostname})
            self.anchor=None
        if t=='pre': self.pre=max(0,self.pre-1)
        if t in self.blocks:self.out.append('\n')
    def handle_data(self,data):
        if not self.hidden:self.out.append(data if self.pre else re.sub(r'\s+',' ',data))
def clean(text):
    text=re.sub('[\u200b-\u200f\u2060\u00ad\ufeff\u202a-\u202e]','',text.replace('\r','').replace('\xa0',' '))
    text=re.sub('[ \t]+',' ',text)
    return re.sub(r'\n{3,}','\n\n',re.sub(' *\n *','\n',text)).strip()
def content(raw,ishtml):
    if not ishtml:
        links=[]
        for url in re.findall(r'https?://[^\s<>"]{3,2000}',raw)[:20]:
            if safe_url(url):links.append(dict(title=url[:95],url=url,host=urlparse(url).hostname))
        return clean(raw),links
    h=Reader()
    try:h.feed(raw);h.close()
    except (ValueError,AssertionError,RecursionError):pass
    return clean(''.join(h.out)),h.links
def stamp(s):
    try:return int(email.utils.parsedate_to_datetime(s).timestamp()*1000)
    except Exception:return 0
def identify(mid,subject,addr,date):
    return hashlib.sha256((mid.strip().strip('<>') or (subject+addr+str(date))).encode('utf8','replace')).hexdigest()[:32]
def from_snapshot(m,folder):
    def names(k):return [x.get('address') or '' for x in m.get(k) or [] if x.get('address')]
    sender=(m.get('sender') or [{}])[0]
    addr=sender.get('address') or ''
    text,links=content(m.get('body_html') or '',True)
    subject=m.get('subject') or ''
    date=stamp(m.get('date'));mid=m.get('message_id_header') or ''
    return dict(id=identify(mid,subject,addr,date),snapshotID=hashlib.sha256((m.get('id') or '').encode()).hexdigest()[:14],mid=mid,box=folder,subject=subject,
        fromAddr=addr,name=sender.get('name') or addr.split('@')[0],to=names('to'),cc=names('cc'),
        replyTo=names('reply_to'),date=date,body=text[:120000],links=links,read=m.get('is_read',False),
        flagged=m.get('is_flagged',False),partial=bool(m.get('body_truncated') or not text),
        files=[{'name':a.get('filename') or 'Attachment','size':a.get('size') or a.get('size_bytes') or 0} for a in (m.get('attachments') or []) if not a.get('is_inline')])
def guard(result):
    if result[0]!='OK':
        response=next((item for item in result[1] or [] if isinstance(item, bytes)),b'')
        raise imap_problem(imaplib.IMAP4.error(response.decode('utf-8','replace')), 'mailbox')
    return result[1]
def quote(s):return '"'+s.replace('\\','\\\\').replace('"','\\"')+'"'
def decode_mailbox(raw):
    """Decode RFC 3501 modified UTF-7 mailbox names for presentation."""
    value=raw.decode('ascii','replace') if isinstance(raw,bytes) else str(raw)
    def sub(m):
        token=m.group(1)
        if token==',':return '&'
        try:return base64.b64decode(token.replace(',','/').encode()+b'===').decode('utf-16-be')
        except Exception:return m.group(0)
    return re.sub(r'&([^-]*)-',sub,value)
def mailbox_wire(raw):
    return raw.decode('ascii','strict') if isinstance(raw,bytes) else str(raw)
ZEN_FOLDER = 'Buddha Mail Settings'
DESK_FLAG = '$BuddhaDesk'
ZEN_VALUE = re.compile(r'1-[0-9]{13}-[01]{12}-(?:1|2|3|5|7)-(?:15|30|60)')

def zen_record(value):
    return ('From: Buddha Mail <settings@buddhamail.invalid>\r\n'
            'Subject: Mail preferences\r\nX-Buddha-Preferences: '+value+
            '\r\n\r\nApp settings for your devices. No email content is stored here.\r\n').encode('ascii')

def zen_preferences(im, folders, outgoing=None):
    """Only numeric switches are shared. Never send a message or store mail content."""
    if outgoing is not None:
        if not isinstance(outgoing,str) or not ZEN_VALUE.fullmatch(outgoing):
            raise Problem('Invalid Zen preferences.')
        if ZEN_FOLDER not in folders:
            guard(im.create(quote(ZEN_FOLDER)))
        guard(im.append(quote(ZEN_FOLDER),r'(\Draft \Seen)',None,zen_record(outgoing)))
        return outgoing
    if ZEN_FOLDER not in folders: return None
    if not int(guard(im.select(quote(ZEN_FOLDER),readonly=True))[0]): return None
    rows=guard(im.fetch('*','(FLAGS BODY.PEEK[]<0.512>)'))
    for row in rows:
        if isinstance(row,tuple) and b'\\draft' in row[0].lower() and b'\\deleted' not in row[0].lower():
            value=email.message_from_bytes(row[1]).get('X-Buddha-Preferences','').strip()
            if ZEN_VALUE.fullmatch(value) and row[1]==zen_record(value):return value
    return None

def display_boxes(folders):
    result=[];seen=set()
    for label,wire in folders.items():
        if wire==ZEN_FOLDER:continue
        canonical=next((alias for alias in MAILBOXES if alias in folders and folders[alias]==wire),None)
        name=canonical or label
        if wire not in seen:
            result.append(name);seen.add(wire)
    return result
def login(user,pw,username_mode='full',timeout=24):
    try:
        im=imaplib.IMAP4_SSL('imap.mail.me.com',993,ssl_context=CTX,timeout=timeout)
    except (imaplib.IMAP4.error,OSError) as error:
        raise imap_problem(error,'connect') from None
    try:
        username=user.split('@',1)[0] if username_mode=='short' else user
        im.login(username,pw)
        im.capabilities=tuple(b.decode('ascii','ignore').upper() for b in guard(im.capability())[0].split())
    except (imaplib.IMAP4.error,OSError,ConnectionProblem) as error:
        try:im.shutdown()
        except OSError:pass
        if isinstance(error,ConnectionProblem):raise
        phase='mailbox' if im.state=='AUTH' else 'login'
        raise imap_problem(error,phase) from None
    return im
def boxes(im):
    found={}
    for line in guard(im.list()):
        if not isinstance(line,bytes):continue
        m=re.match(rb'\(([^)]*)\)\s+(?:"(?:[^"\\]|\\.)*"|NIL)\s+(.+)',line)
        if not m:continue
        flags=m[1].lower().split()
        if b'\\noselect' in flags:continue
        token=m[2].strip()
        if token.startswith(b'"') and token.endswith(b'"'):token=token[1:-1].replace(b'\\"',b'"').replace(b'\\\\',b'\\')
        name=mailbox_wire(token)
        display=decode_mailbox(token)
        if display.casefold()==DECISION_BOX.casefold():continue
        for box,default in MAILBOXES.items():
            if ('\\'+box).lower().encode() in flags:found[box]=name
            elif display.lower()==default.lower():found.setdefault(box,name)
        found.setdefault(display,name)
    found['Inbox']='INBOX'
    return found
def select(im,folders,box,write=False,expected=None):
    if box not in folders:raise Problem('This mailbox is unavailable on iCloud.')
    count=int(guard(im.select(quote(folders[box]),readonly=not write))[0])
    valid=(im.response('UIDVALIDITY')[1] or [None])[0]
    if not valid or (expected is not None and str(expected)!=valid.decode()):
        raise Problem('The mailbox changed. Refresh before continuing.')
    return count,valid.decode()
def headers(m,k):
    try:return str(m.get(k,'') or '').strip()
    except Exception:return ''
def rawparts(m):
    result=[]
    for part in m.walk():
        if part.is_multipart():continue
        try:name=part.get_filename()
        except Exception:name=None
        if name or part.get_content_disposition()=='attachment':
            data=part.get_payload(decode=True) or b''
            # Keep the index stable across list, preview, pin and Save As.
            content_type=part.get_content_type().lower()
            if not name:
                fallback={'application/pdf':'.pdf','image/png':'.png','image/jpeg':'.jpg','image/gif':'.gif','text/plain':'.txt'}
                name='Attachment'+fallback.get(content_type,'')
            result.append(({'name':name,'type':content_type,'size':len(data),'index':len(result)},data))
    return result
SNOOZE_PREFIX = '$LumenSnooze-v1-'

def snooze_states(flags):
    flag_list = re.search(rb'\bFLAGS[ ]*\(([^)]*)\)', flags, re.I)
    if not flag_list:
        return []
    states = []
    for keyword in flag_list[1].split():
        parts = re.fullmatch(rb'\$LumenSnooze-v1-([0-9]{1,13})-([0-9]{1,10})', keyword, re.I)
        if parts:
            revision, wake = map(int, parts.groups())
            if 0 < revision <= 9_999_999_999_999 and wake <= 4_102_444_800:
                states.append((revision, wake, f'{SNOOZE_PREFIX}{revision}-{wake}'))
    return sorted(states)

def snooze_flags(im, uid):
    rows = guard(im.uid('FETCH', uid, '(UID FLAGS)'))
    for row in rows:
        if isinstance(row, bytes) and re.search(rb'\bUID '+uid.encode()+rb'\b', row, re.I):
            if b'\\deleted' not in row.lower() and re.search(rb'\bFLAGS[ ]*\(', row, re.I):
                return snooze_states(row)
    raise Problem('This message moved. Refresh Inbox.')

def set_snooze(im, uid, wake, only_if_unset=False):
    if type(wake) is not int or (wake != 0 and not time.time() < wake <= 4_102_444_800):
        raise Problem('Choose a future time to snooze this message.')
    old = snooze_flags(im, uid)
    if only_if_unset and old:
        return old[-1][2]
    revision = max(int(time.time()*1000), old[-1][0] + 1 if old else 1)
    keyword = f'{SNOOZE_PREFIX}{revision}-{wake}'
    guard(im.uid('STORE',uid,'+FLAGS.SILENT',f'({keyword})'))
    confirmed = snooze_flags(im, uid)
    if not confirmed or confirmed[-1][0] < revision:
        raise Problem('iCloud Mail didn’t save the snooze. Refresh and try again.')
    current = confirmed[-1][2]
    obsolete = [state[2] for state in old if state[2] != current]
    if obsolete:
        try:guard(im.uid('STORE',uid,'-FLAGS.SILENT','('+' '.join(obsolete)+')'))
        except Exception:pass
    return current

def parse(raw,flags,folder,uid,valid,partial=False,*,format_body=True):
    m=email.message_from_bytes(raw,policy=email.policy.default)
    name,addr=email.utils.parseaddr(headers(m,'From'))
    def addrs(k):return [a for n,a in email.utils.getaddresses([headers(m,k)]) if a]
    date=stamp(headers(m,'Date'));subject=headers(m,'Subject');mid=headers(m,'Message-ID')
    def body_part(preference):
        try:return m.get_body(preferencelist=(preference,))
        except (ValueError, LookupError, RecursionError):return None
    def decode(part):
        if part is None:return ''
        try:return part.get_content(errors='replace')
        except (ValueError, LookupError, UnicodeError, TypeError):
            return (part.get_payload(decode=True) or b'').decode('utf8','replace')
    plain_part, html_part=body_part('plain'),body_part('html')
    source=decode(plain_part)
    text,links=content(source[:1500000],False)
    if not text and html_part is not None:
        text,links=content(decode(html_part)[:1500000],True)
    result=dict(id=identify(mid,subject,addr,date),name=name or addr.split('@')[0],fromAddr=addr,to=addrs('To'),
        replyTo=addrs('Reply-To'),cc=addrs('Cc'),mid=mid,date=date,subject=subject,body=text[:500000],links=links,
        read=b'\\seen' in flags.lower(),flagged=b'\\flagged' in flags.lower(),partial=partial,box=folder,uid=uid,valid=valid,
        files=[f for f,d in rawparts(m)],listMail=bool(headers(m,'List-Unsubscribe') or headers(m,'List-ID')))
    result['htmlAvailable']=html_part is not None
    snooze = snooze_states(flags) if folder == 'Inbox' else []
    result['desk']=bool(re.search(rb'\bFLAGS *\([^)]*\$BuddhaDesk(?=[ )])',flags,re.I)) if folder=='Inbox' else False
    result['replyIDs']=re.findall(r'<[^<>\s]{1,500}>',headers(m,'In-Reply-To')+' '+headers(m,'References'))[-30:]
    result['snoozeKeyword'] = snooze[-1][2] if snooze else None
    if format_body and not partial and html_part is not None:
        try:
            rich=format_message(decode(html_part),m,html_part)
            if rich and rich['body']:result['rich']=rich
        except (ValueError, LookupError, AssertionError, RecursionError):
            pass
    return result

def read_batch(im,folder,uids,valid):
    if not uids:return []
    seq=','.join(map(str,uids))
    data=guard(im.uid('FETCH',seq,'(UID FLAGS RFC822.SIZE BODY.PEEK[]<0.65536>)'))
    result=[]
    for row in data:
        if not isinstance(row,tuple): continue
        info,raw=row
        if b'\\deleted' in info.lower():continue
        uid=int(re.search(rb'\bUID (\d+)',info)[1]);size=int(re.search(rb'RFC822.SIZE (\d+)',info)[1])
        result.append(parse(raw,info,folder,uid,valid,len(raw)<size,format_body=False))
    return result
def search_page_ids(im,box,query,before):
    args=['UNDELETED']
    if before:args=['UID','1:'+str(max(1,int(before)-1))]+args
    if not query:
        return guard(im.uid('SEARCH',None,*args))[0].split()
    if len(query)>200 or any(ord(c)<32 or ord(c)==127 for c in query):
        raise Problem('Search iCloud with up to 200 characters on one line.')
    if not query.isascii():
        # imaplib sends this single UTF-8 literal after the server's continuation.
        # Never place unquoted user input in an IMAP command.
        im.literal=query.encode('utf-8')
        try:
            data=guard(im.uid('SEARCH',None,'CHARSET','UTF-8',*args,'TEXT'))
        finally:
            im.literal=None
    elif box=='Archive':
        # Include message text, even for older mail that has never been downloaded.
        data=guard(im.uid('SEARCH',None,*args,'TEXT',quote(query)))
    else:
        q=quote(query)
        data=guard(im.uid('SEARCH',None,*args,'OR','OR','FROM',q,'TO',q,'SUBJECT',q))
    if not data or not all(isinstance(line,bytes) for line in data):
        raise Problem('iCloud did not return search results. Try again.')
    ids=b' '.join(data).split()
    if any(not uid.isdigit() or len(uid)>10 or not 0<int(uid)<=4294967295 for uid in ids):
        raise Problem('iCloud returned an invalid result. Try again.')
    return sorted(set(ids),key=int)

def page(im,folders,p):
    box=p['box'];count,valid=select(im,folders,box,expected=p.get('valid'))
    if not count:return dict(rows=[],more=False,boxes=display_boxes(folders),total=0,matched=0,valid=valid)
    query=p.get('query','').strip()
    uids=search_page_ids(im,box,query,p.get('before'))
    n=min(120,max(1,int(p.get('limit',50))))
    wanted=[int(u) for u in uids[-n:]]
    rows=[]
    for i in range(0,len(wanted),20):rows+=read_batch(im,box,wanted[i:i+20],valid)
    cursor=min(wanted) if wanted else None
    if box=='Inbox' and not query and not p.get('before') and len(uids)>n:
        # Include older flagged messages without altering the normal page cursor.
        try:
            flagged=set(map(int,guard(im.uid('SEARCH',None,'UNDELETED','FLAGGED'))[0].split()))
            extra=sorted(flagged-set(wanted))[-100:]
            for start in range(0,len(extra),20):
                rows+=read_batch(im,box,extra[start:start+20],valid)
        except (Problem,imaplib.IMAP4.error):pass
    if box=='Inbox' and p.get('desk') and not query and not p.get('before') and len(uids)>n:
        # Include older hand-offs without changing normal pagination.
        try:
            extra=set(map(int,guard(im.uid('SEARCH',None,'UNDELETED','KEYWORD',DESK_FLAG))[0].split()))-set(wanted)
            if extra:rows+=read_batch(im,box,sorted(extra-{r['uid'] for r in rows})[-20:],valid)
        except (Problem,imaplib.IMAP4.error):pass
    return dict(rows=sorted(rows,key=lambda a:a['uid'],reverse=True),more=len(uids)>n,boxes=display_boxes(folders),
                total=count,matched=len(uids),cursor=cursor,valid=valid)
def fetch_one(im,p,valid):
    uid=str(int(p['uid']))
    meta=guard(im.uid('FETCH',uid,'(UID RFC822.SIZE)'))
    if not meta or not meta[0]:raise Problem('Message no longer in this mailbox. Refresh to update.')
    if int(re.search(rb'RFC822.SIZE (\d+)',meta[0])[1])>MAX_MESSAGE:raise Problem('Use iCloud.com for messages larger than 34 MB.')
    for row in guard(im.uid('FETCH',uid,'(UID FLAGS BODY.PEEK[])')):
        if isinstance(row,tuple):
            flags,raw=row
            if p['action']=='file':
                files=rawparts(email.message_from_bytes(raw,policy=email.policy.default))
                index=p.get('index')
                if type(index) is not int or not 0<=index<len(files):
                    raise Problem('This attachment is unavailable. Refresh the message and try again.')
                item,blob=files[index]
                return dict(name=item['name'],type=item['type'],data=base64.b64encode(blob).decode())
            return parse(raw,flags,p['box'],int(uid),valid)
    raise Problem('Message unavailable. Refresh and try again.')
def modify(im,folders,p):
    uid=str(int(p['uid']))
    if p['action']=='move':
        target=p['target']
        if target not in folders or p['box']==target:
            raise Problem('Destination unavailable.')
        if 'MOVE' in im.capabilities:
            guard(im.uid('MOVE',uid,quote(folders[target])))
        elif 'UIDPLUS' in im.capabilities:
            guard(im.uid('COPY',uid,quote(folders[target])))
            try:
                guard(im.uid('STORE',uid,'+FLAGS.SILENT','(\\Deleted)'))
                guard(im.uid('EXPUNGE',uid))
            except Exception:
                raise Problem('Copied to '+target+'. Refresh both folders before retrying the move.')
        else:raise Problem('Safe move is unavailable. Use iCloud.com to move this message.')
    else:
        flag={'read':'\\Seen','star':'\\Flagged'}[p['action']]
        guard(im.uid('STORE',uid,('+' if p['on'] else '-')+'FLAGS.SILENT','('+flag+')'))
        if p['action']=='star':
            data=guard(im.uid('FETCH',uid,'(UID FLAGS)'))
            flags=next((imaplib.ParseFlags(line) for line in data if isinstance(line,bytes)
                        and re.search(rb'\bUID '+uid.encode()+rb'\b',line) and b'FLAGS (' in line),None)
            if flags is None or (b'\\flagged' in [f.lower() for f in flags])!=bool(p['on']):
                raise Problem('iCloud did not confirm the pin.')
    return dict(ok=True)

def batch(im,folders,p):
    results=[]
    selected=None
    for item in p.get('items',[]):
        try:
            box=item.get('box');uid_value=item.get('uid');expected=item.get('valid')
            if not isinstance(box,str) or not box or box not in folders:raise Problem('Mailbox unavailable.')
            if not isinstance(uid_value,(str,int)) or not str(uid_value).isdigit() or int(uid_value)<=0:raise Problem('Message UID is invalid.')
            if expected is None or not str(expected).isdigit() or int(expected)<=0:raise Problem('Mailbox validity is required. Refresh before continuing.')
            uid=str(int(uid_value))
            if selected is None or selected[0]!=box or (expected is not None and selected[1]!=str(expected)):
                _,valid=select(im,folders,box,True,expected)
                selected=(box,valid)
            else:
                valid=selected[1]
                if expected is not None and str(expected)!=valid:raise Problem('The mailbox changed. Refresh before continuing.')
            if p['op']=='desk':
                if box!='Inbox' or folders[box]!='INBOX' or type(item.get('on')) is not bool:
                    raise Problem('Select a message in Inbox.')
                snooze_flags(im,uid)  # verify UID and that the row is not deleted
                guard(im.uid('STORE',uid,'+FLAGS.SILENT' if item['on'] else '-FLAGS.SILENT','('+DESK_FLAG+')'))
                rows=guard(im.uid('FETCH',uid,'(UID FLAGS)'))
                row=next((v for v in rows if isinstance(v,bytes) and re.search(rb'\bUID '+uid.encode()+rb'\b',v)),None)
                if not row or b'\\deleted' in row.lower() or bool(re.search(rb'\$BuddhaDesk(?=[ )])',row,re.I))!=item['on']:
                    raise Problem('Could not confirm the desktop hand-off. Refresh and retry.')
                results.append({'ok':True,'desk':item['on']})
                continue
            if p['op']=='snooze':
                if box != 'Inbox' or folders[box] != 'INBOX':
                    raise Problem('Snooze is available in Inbox.')
                keyword = set_snooze(im, uid, item.get('wake'), item.get('onlyIfUnset') is True)
                results.append({'ok':True,'snoozeKeyword':keyword})
                continue
            meta=guard(im.uid('FETCH',uid,'(UID FLAGS)'))
            info=next((row for row in meta if isinstance(row,bytes) and re.search(rb'\bUID '+uid.encode()+rb'\b',row)),None)
            if not info:raise Problem('Message no longer in this mailbox. Refresh to update.')
            was_seen=b'\\seen' in info.lower()
            if p['op']=='read':
                want_seen=bool(p.get('on'))
                if want_seen!=was_seen:guard(im.uid('STORE',uid,('+' if want_seen else '-')+'FLAGS.SILENT','(\\Seen)'))
            elif p['op']=='move':
                if box not in folders or p.get('target') not in folders or box==p.get('target'):raise Problem('Destination unavailable.')
                mark=bool(p.get('markRead',p.get('target')=='Archive'))
                if mark and not was_seen:guard(im.uid('STORE',uid,'+FLAGS.SILENT','(\\Seen)'))
                try:modify(im,folders,dict(action='move',uid=uid,box=box,target=p['target']))
                except Exception:
                    if mark and not was_seen:
                        try:guard(im.uid('STORE',uid,'-FLAGS.SILENT','(\\Seen)'))
                        except Exception:pass
                    raise
            else:raise Problem('Unknown batch operation.')
            results.append({'ok':True})
        except Exception as e:
            # A failed SELECT may have changed the server-side mailbox.
            selected=None
            results.append({'ok':False,'error':str(e)[:300] or 'Operation failed.'})
    return {'results':results}

def compose(user,p):
    m=EmailMessage(policy=email.policy.SMTP)
    sender=p.get('fromAddress',user)
    if not isinstance(sender,str) or any(c in sender for c in '\r\n') or not re.fullmatch(r'[^@\s<>(),;:"]+@[^@\s<>(),;:"]+\.[^@\s<>(),;:"]+',sender):
        raise Problem('Check the selected sending address.')
    m['From']=sender;m['Subject']=p.get('subject','');m['Date']=email.utils.formatdate(localtime=True)
    m['Message-ID']=email.utils.make_msgid(domain=user.split('@')[-1])
    if re.fullmatch('<[^<>\\s]+@[^<>\\s]+>',p.get('mid','')):
        m['In-Reply-To']=p['mid'];m['References']=p['mid']
    dest=[]
    for k in ('To','Cc','Bcc'):
        s=p.get(k.lower(),'').strip()
        if not s:continue
        if '\n' in s or '\r' in s:raise Problem('Check recipient addresses.')
        addrs=email.utils.getaddresses([s.replace(';',',')])
        if not addrs or any(not re.fullmatch(r'[^@,\s<>]+@[^@,\s<>]+',a) for n,a in addrs):
            raise Problem('Check recipient addresses.')
        dest.extend(a for n,a in addrs)
        if k!='Bcc':m[k]=', '.join(email.utils.formataddr(a) for a in addrs)
    if not dest:raise Problem('Enter a recipient.')
    m.set_content(p.get('body',''))
    size=0
    for filename in p.get('paths',[]):
        path=Path(filename);size+=path.stat().st_size
        if size>14*1024*1024:raise Problem('Attachments must total 14 MB or less.')
        mt=(mimetypes.guess_type(path.name)[0] or 'application/octet-stream').split('/')
        m.add_attachment(path.read_bytes(),maintype=mt[0],subtype=mt[1],filename=path.name)
    # Native clients supply decrypted copies directly over the private worker
    # pipe. Neither the web view nor a temporary file sees the file contents.
    for pinned in p.get('pinnedAttachments',[]):
        name=pinned.get('name','')
        if not name or any(c in name for c in ('/',chr(92),chr(0),'\r','\n')) or name in ('.','..'):
            raise Problem('Check the pinned filename.')
        try:data=base64.b64decode(pinned['data'],validate=True)
        except (ValueError,KeyError,TypeError):raise Problem('Reattach the pinned file before sending.')
        size+=len(data)
        if size>14*1024*1024:raise Problem('Attachments must total 14 MB or less.')
        mt=(mimetypes.guess_type(name)[0] or 'application/octet-stream').split('/')
        m.add_attachment(data,maintype=mt[0],subtype=mt[1],filename=name)
    return m,list(dict.fromkeys(dest))
def send(im,folders,user,pw,p):
    m,dest=compose(user,p);sender=str(m['From']);wire=m.as_bytes()
    try:
        smtp=smtplib.SMTP('smtp.mail.me.com',587,timeout=25)
        try:
            smtp.ehlo();smtp.starttls(context=CTX);smtp.ehlo();smtp.login(user,pw)
            failed=smtp.sendmail(sender,dest,wire)
        finally:smtp.close()
    except smtplib.SMTPAuthenticationError:raise Problem('iCloud SMTP sign-in failed. Check your primary address and app-specific password.')
    except smtplib.SMTPSenderRefused:raise Problem('iCloud rejected the From address. Check that this alias or custom domain is enabled in iCloud Mail.')
    except smtplib.SMTPResponseException:raise Problem('The outgoing server rejected the message. Check recipients and size.')
    except smtplib.SMTPRecipientsRefused:raise Problem('The recipients were refused by iCloud.')
    except Exception:raise Problem('Delivery could not be confirmed. Check Sent before trying again.')
    warn=''
    try:
        select(im,folders,'Sent')
        existing=guard(im.uid('SEARCH',None,'HEADER','Message-ID',quote(str(m['Message-ID']))))[0]
        if not existing:guard(im.append(quote(folders['Sent']),'(\\Seen)',imaplib.Time2Internaldate(time.time()),wire))
    except Exception:warn='Sent, but the copy in Sent could not be confirmed.'
    if failed:warn='Sent only to accepted recipients. Rejected: '+', '.join(failed)
    return dict(ok=True,warning=warn,sentID=str(m['Message-ID']))
# Immutable sender decisions live in one private IMAP mailbox. Nothing is sent
# over SMTP or written to an Inbox message. The digest identifies the canonical
# bytes, not the author. Trust comes from authenticated access to this mailbox,
# the Draft flag and rejecting any message with additional or delivery headers.
_LEGACY_ID = '0' * 32

def _decision_scope(user):
    match = re.fullmatch(r'([^@\s]+)@(?:icloud|me|mac)\.com', user.strip().lower())
    if not match:
        raise Problem('Connect with your primary iCloud address to sync sender decisions.')
    return hashlib.sha256(match[1].encode('utf8')).hexdigest()

def _valid_decision(record):
    if not isinstance(record, dict) or set(record) != {'host','decision','ms','id'}:
        return False
    host, decision, ms, ident = (record[k] for k in ('host','decision','ms','id'))
    if (not isinstance(host,str) or not 3 <= len(host) <= 253 or '.' not in host or
        not all(re.fullmatch(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?', label) for label in host.split('.'))):
        return False
    if (decision not in ('allowed','declined','pending') or type(ms) is not int or
        not 1 <= ms <= int(time.time()*1000) + 86400000 or
        not isinstance(ident,str) or not re.fullmatch('[0-9a-f]{32}',ident)):
        return False
    return (ident == _LEGACY_ID and decision != 'pending') if ms == 1 else ident != _LEGACY_ID

def decision_wire(user,record):
    if not _valid_decision(record):
        raise Problem('Invalid sender decision.')
    body = 'BMD1 {} {host} {decision} {ms} {id}'.format(_decision_scope(user),**record)
    digest = hashlib.sha256(body.encode('ascii')).hexdigest()
    return ('From: Buddha Mail <decisions@buddhamail.invalid>\r\n'
            'Subject: Buddha Mail decision v1\r\n'
            f'Message-ID: <{digest}@buddhamail.invalid>\r\n\r\n{body}\r\n').encode('ascii')

def parse_decision(user,raw):
    if not isinstance(raw,bytes) or len(raw) >= 2048:
        return None
    try:
        line = raw.split(b'\r\n\r\n',1)[1].decode('ascii').removesuffix('\r\n')
        version, scope, host, decision, ms, ident = line.split(' ')
        if version != 'BMD1' or not re.fullmatch(r'[0-9]{1,15}',ms) or scope != _decision_scope(user):
            return None
        record = dict(host=host,decision=decision,ms=int(ms),id=ident)
        if _valid_decision(record) and raw == decision_wire(user,record):
            return record
    except (IndexError,ValueError):
        pass
    return None

def _decision_version(record):
    return record['ms'],record['id'],record['decision']

class SenderSyncProblem(Problem):
    """Expose fixed stage labels only. Never forward account data or server replies."""
    def __init__(self, stage):
        self.stage = stage
        super().__init__('Sender choices could not be synchronized.')

def _remote_decisions(im,user,blocked,expected=None):
    found = {}
    # iCloud can return an empty result for SMALLER even with valid records.
    # Inventory the dedicated folder, then bound the bytes and require Draft,
    # the account scope and canonical content on each individual FETCH.
    search = guard(im.uid('SEARCH',None,'ALL'))
    if not search or not all(isinstance(part,bytes) for part in search):
        raise SenderSyncProblem('read')
    ids = list(dict.fromkeys(b' '.join(search).split()))
    if expected and expected[0] and expected[0].isdigit() and len(ids) < int(expected[0]):
        raise SenderSyncProblem('read')
    if any(not re.fullmatch(rb'[1-9]\d{0,9}',uid) for uid in ids):
        raise Problem('Unable to check saved sender decisions.')
    for offset in range(0,len(ids),100):
        chunk = ids[offset:offset+100]
        fetched = guard(im.uid('FETCH',b','.join(chunk).decode('ascii'),'(UID FLAGS BODY.PEEK[]<0.2048>)'))
        unseen = set(chunk)
        for i,item in enumerate(fetched):
            if not isinstance(item,tuple):
                continue
            meta,raw = item
            literal = re.search(rb'\{(\d+)\}$',meta)
            if i+1 < len(fetched) and isinstance(fetched[i+1],bytes):
                meta += b' ' + fetched[i+1]
            uid = re.search(rb'\bUID\s+(\d+)\b',meta,re.I)
            flags = re.search(rb'\bFLAGS\s*\(([^)]*)\)',meta,re.I)
            if not uid or uid[1] not in unseen or not flags:
                continue
            unseen.remove(uid[1])
            flags = flags[1].lower().split()
            if b'\\deleted' in flags:
                continue
            # iCloud may add one extra CRLF when it stores an IMAP draft.
            # Normalize exactly that representation, only inside this mailbox.
            # A truncated read is never proof of a complete record.
            if (b'\\draft' in flags and literal and int(literal[1]) == len(raw) < 2048
                    and raw.endswith(b'\r\n\r\n')):
                raw = raw[:-2]
            record = parse_decision(user,raw)
            if not record or b'\\draft' not in flags:
                # A rewritten copy is not authoritative, nor proof of absence.
                # Refuse to reappend the same deterministic Message-ID endlessly.
                marker = re.search(rb'(?im)^Message-ID:\s*(<[^>\r\n]+>)',raw)
                if marker:
                    blocked.add(marker[1])
                continue
            host = record['host']
            if host not in found or _decision_version(record) > _decision_version(found[host]):
                found[host] = record
        # Never upload stale state on a partial read. Retry a fresh snapshot.
        if unseen:
            raise SenderSyncProblem('read')
    return found

def sync_domains(im,user,records):
    _decision_scope(user)
    if not isinstance(records,list) or not all(_valid_decision(record) for record in records):
        raise Problem('Invalid sender decision.')
    local = {}
    for record in records:
        host = record['host']
        if host not in local or _decision_version(record) > _decision_version(local[host]):
            local[host] = record
    folder = quote(DECISION_BOX)
    stage = 'open'
    def snapshot():
        # A fresh EXAMINE both fixes the selection and gives us an authoritative
        # zero count. Some iCloud servers omit SEARCH results on empty folders.
        for attempt in range(2):
            try:
                opened = guard(im.select(folder,readonly=True))
                if opened and opened[0] == b'0':
                    return {},set()
                blocked = set()
                return _remote_decisions(im,user,blocked,opened),blocked
            except SenderSyncProblem as error:
                if error.stage != 'read' or attempt:
                    raise
        raise SenderSyncProblem('read')
    try:
        status, data = im.select(folder,readonly=True)
        if status != 'OK':
            if status != 'NO':
                guard((status,data))
            listed = guard(im.list('""',folder))
            if not any(listed):
                if not local:
                    return {'records':[]}
                created = im.create(folder)
                if created[0] not in ('OK','NO'):
                    guard(created)
            # Another device might just have created it. Never mistake
            # an inaccessible folder for an empty one.
            data = guard(im.select(folder,readonly=True))
        stage = 'read'
        blocked = set()
        if data and data[0] == b'0':
            found = {}
        else:
            try:
                found = _remote_decisions(im,user,blocked,data)
            except SenderSyncProblem as error:
                if error.stage != 'read':
                    raise
                found,blocked = snapshot()
        changes = [record for host,record in sorted(local.items())
                   if host not in found or _decision_version(record) > _decision_version(found[host])]
        if changes:
            if any(re.search(rb"Message-ID: (<[^>]+>)",decision_wire(user,record))[1] in blocked for record in changes):
                raise SenderSyncProblem('verify')
            stage = 'write'
            # APPEND is scoped to the dedicated decision folder only. No Inbox
            # flags are touched and no message is submitted to SMTP.
            guard(im.select(folder,readonly=False))
            for record in changes:
                guard(im.append(folder,r'(\Draft \Seen)',None,decision_wire(user,record)))
            stage = 'verify'
            found,_ = snapshot()
            for record in changes:
                remote = found.get(record['host'])
                if not remote or _decision_version(remote) < _decision_version(record):
                    raise SenderSyncProblem('verify')
        return {'records':list(found.values())}
    except ConnectionProblem as error:
        if error.code != 'imap-protocol-error':
            raise
        raise SenderSyncProblem(stage) from None
    except imaplib.IMAP4.abort:
        raise
    except imaplib.IMAP4.error:
        raise SenderSyncProblem(stage) from None


def request(p):
    action=p['action']
    if action=='snapshot':return [from_snapshot(m,p['box']) for m in p['messages']]
    user=p['user'];pw=p['password']
    im=login(user,pw,p.get('imapUsernameMode','full'),timeout=8) if action=='domainSync' else login(user,pw,p.get('imapUsernameMode','full'))
    try:
        if action=='domainSync':return sync_domains(im,user,p.get('records'))
        folders=boxes(im)
        if action=='zenPreferences':return dict(preferences=zen_preferences(im,folders,p.get('value')))
        if action=='page':
            result=page(im,folders,p)
            if p.get('box')=='Inbox' and not p.get('before') and not p.get('query') and ZEN_FOLDER in folders:
                try:result['zenPreferences']=zen_preferences(im,folders)
                except Exception:result['zenError']=True
            return result
        if action=='send':return send(im,folders,user,pw,p)
        if action=='batch':
            if p.get('op') not in ('move','read','snooze','desk'):raise Problem('Unknown batch operation.')
            return batch(im,folders,p)
        if action not in ('file','open','move','read','star'):raise Problem('Unknown action.')
        _,valid=select(im,folders,p['box'],action in ('move','read','star'),p['valid'])
        if action in ('file','open'):return fetch_one(im,p,valid)
        return modify(im,folders,p)
    finally:
        try:im.logout()
        except Exception:pass

def response(p):
    try:return {'result':request(p)}
    except SenderSyncProblem as error:
        return {'result':{'senderSyncFailure':error.stage}}
    except ConnectionProblem as error:
        return {'error':str(error),'code':error.code,'phase':error.phase}
    except Problem as error:
        return {'error':str(error)}
    except (imaplib.IMAP4.error,OSError) as error:
        failure=imap_problem(error,'mailbox')
        return {'error':str(failure),'code':failure.code,'phase':failure.phase}
    except Exception:
        return {'error':'iCloud could not complete this request. Refresh and try again.'}

if __name__=='__main__':
    try: result=response(json.load(sys.stdin))
    except (ValueError,TypeError): result={'error':'Invalid mail request.'}
    print(json.dumps(result,ensure_ascii=True,separators=(',',':')))
