"""Lumen's single-request mail worker. The app supplies credentials via a private pipe."""
import base64, datetime, email, email.policy, email.utils, hashlib, html.parser
import imaplib, json, mimetypes, os, re, smtplib, socket, ssl, sys, time
from email.message import EmailMessage
from pathlib import Path
from urllib.parse import urlparse

CTX = ssl.create_default_context()
MAILBOXES = {'Inbox':'INBOX', 'Sent':'Sent Messages', 'Archive':'Archive', 'Trash':'Deleted Messages', 'Junk':'Junk', 'Drafts':'Drafts'}
MAX_MESSAGE = 34*1024*1024
class Problem(Exception): pass

def safe_url(url):
    try:
        p=urlparse(url)
        return p.scheme.lower() in ('https','http') and bool(p.hostname) and not p.username and not p.password
    except ValueError: return False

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
    if result[0]!='OK':raise Problem('iCloud declined the request. Refresh the mailbox and try again.')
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
def display_boxes(folders):
    result=[];seen=set()
    for label,wire in folders.items():
        canonical=next((alias for alias in MAILBOXES if alias in folders and folders[alias]==wire),None)
        name=canonical or label
        if wire not in seen:
            result.append(name);seen.add(wire)
    return result
def login(user,pw):
    im=imaplib.IMAP4_SSL('imap.mail.me.com',993,ssl_context=CTX,timeout=24)
    try:im.login(user,pw)
    except imaplib.IMAP4.error:
        try: im.login(user.split('@')[0],pw)
        except imaplib.IMAP4.error: raise Problem('Apple could not sign in. Check your iCloud Mail address and app-specific password.')
    im.capabilities=tuple(b.decode('ascii','ignore').upper() for b in guard(im.capability())[0].split())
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
            result.append(({'name':name or 'Attachment','size':len(data),'index':len(result)},data))
    return result
def parse(raw,flags,folder,uid,valid,partial=False):
    m=email.message_from_bytes(raw,policy=email.policy.default)
    name,addr=email.utils.parseaddr(headers(m,'From'))
    def addrs(k):return [a for n,a in email.utils.getaddresses([headers(m,k)]) if a]
    date=stamp(headers(m,'Date'));subject=headers(m,'Subject');mid=headers(m,'Message-ID')
    try: part=m.get_body(preferencelist=('plain','html'))
    except Exception: part=None
    text='';links=[]
    if part:
        try: source=part.get_content(errors='replace')
        except Exception:source=(part.get_payload(decode=True) or b'').decode('utf8','replace')
        if isinstance(source,str):text,links=content(source[:1500000],part.get_content_type()=='text/html')
    return dict(id=identify(mid,subject,addr,date),name=name or addr.split('@')[0],fromAddr=addr,to=addrs('To'),
        replyTo=addrs('Reply-To'),cc=addrs('Cc'),mid=mid,date=date,subject=subject,body=text[:500000],links=links,
        read=b'\\seen' in flags.lower(),flagged=b'\\flagged' in flags.lower(),partial=partial,box=folder,uid=uid,valid=valid,
        files=[f for f,d in rawparts(m)],listMail=bool(headers(m,'List-Unsubscribe') or headers(m,'List-ID')))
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
        result.append(parse(raw,info,folder,uid,valid,len(raw)<size))
    return result
def page(im,folders,p):
    box=p['box'];count,valid=select(im,folders,box,expected=p.get('valid'))
    if not count:return dict(rows=[],more=False,boxes=display_boxes(folders),total=0,matched=0,valid=valid)
    query=p.get('query','').strip()
    if query:
        if not query.isascii() or any(ord(c)<32 for c in query):raise Problem('Use the local search for non-ASCII text.')
        q=quote(query[:200])
        args=['UNDELETED','OR','OR','FROM',q,'TO',q,'SUBJECT',q]
    else:args=['UNDELETED']
    if p.get('before'):args=['UID','1:'+str(max(1,int(p['before'])-1))]+args
    uids=guard(im.uid('SEARCH',None,*args))[0].split()
    n=min(120,max(1,int(p.get('limit',50))))
    wanted=[int(u) for u in uids[-n:]]
    rows=[]
    for i in range(0,len(wanted),20):rows+=read_batch(im,box,wanted[i:i+20],valid)
    return dict(rows=sorted(rows,key=lambda a:a['uid'],reverse=True),more=len(uids)>n,boxes=display_boxes(folders),
                total=count,matched=len(uids),cursor=min(wanted) if wanted else None,valid=valid)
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
                item,blob=files[int(p['index'])]
                return dict(name=item['name'],data=base64.b64encode(blob).decode())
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
    return dict(ok=True,warning=warn)
def request(p):
    action=p['action']
    if action=='snapshot':return [from_snapshot(m,p['box']) for m in p['messages']]
    user=p['user'];pw=p['password']
    im=login(user,pw)
    try:
        folders=boxes(im)
        if action=='page':return page(im,folders,p)
        if action=='send':return send(im,folders,user,pw,p)
        if action=='batch':
            if p.get('op') not in ('move','read'):raise Problem('Unknown batch operation.')
            return batch(im,folders,p)
        if action not in ('file','open','move','read','star'):raise Problem('Unknown action.')
        _,valid=select(im,folders,p['box'],action in ('move','read','star'),p['valid'])
        if action in ('file','open'):return fetch_one(im,p,valid)
        return modify(im,folders,p)
    finally:
        try:im.logout()
        except Exception:pass

if __name__=='__main__':
    try:result={'result':request(json.load(sys.stdin))}
    except Problem as err:result={'error':str(err)}
    except (OSError,ssl.SSLError,imaplib.IMAP4.abort):result={'error':'Could not reach iCloud securely. Check your connection and retry.'}
    except Exception:result={'error':'iCloud could not complete this request. Refresh and try again.'}
    print(json.dumps(result,ensure_ascii=True,separators=(',',':')))

