"""Build a limited HTML document from the selected MIME body."""
import base64
import html
from html.parser import HTMLParser
import re
from urllib.parse import unquote, urlsplit

TAGS = set(('a abbr article aside b blockquote br caption center code col colgroup dd del div dl dt em '
            'figcaption figure font footer h1 h2 h3 h4 h5 h6 header hr i img ins li main ol p pre s '
            'section small span strong sub sup table tbody td tfoot th thead tr u ul wbr').split())
VOID = set('area base br col embed hr img input link meta param source track wbr'.split())
DROP = set('script iframe object svg math template noscript audio video canvas title textarea select button xmp'.split())
PROPERTIES = set((
    'background background-color border border-top border-right border-bottom border-left border-width border-style '
    'border-color border-radius border-collapse border-spacing box-sizing color display direction float font font-family '
    'font-size font-style font-weight height letter-spacing line-height list-style-type margin margin-top margin-right '
    'margin-bottom margin-left max-height max-width min-height min-width opacity overflow-wrap padding padding-top '
    'padding-right padding-bottom padding-left table-layout text-align text-decoration text-indent text-transform '
    'vertical-align visibility white-space width word-break').split())
VALUE = re.compile(r'''[-\w\s#%.,!+/()'"*]+''', re.ASCII)
FUNCTIONS = {'rgb', 'rgba', 'hsl', 'hsla', 'calc', 'min', 'max', 'clamp'}
SELECTOR = re.compile(r'[a-zA-Z0-9_ .#:>+~,\-]+')
MEDIA = re.compile(r'(?:only\s+)?(?:screen\s+and\s+)?\(\s*(?:max|min)-width\s*:\s*\d{1,4}(?:px|em)\s*\)', re.I)
MAX_SOURCE = 1_500_000
MAX_EMBEDDED = 4_000_000
IMAGE_TYPES = {
    'image/png': lambda b: b.startswith(b'\x89PNG\r\n\x1a\n'),
    'image/jpeg': lambda b: b.startswith(b'\xff\xd8\xff'),
    'image/gif': lambda b: b.startswith((b'GIF87a', b'GIF89a')),
    'image/webp': lambda b: b.startswith(b'RIFF') and b[8:12] == b'WEBP',
}


def web_url(value, https_only=False):
    if len(value) > 6000 or re.search(r'[\s\\\x00-\x1f\x7f]', value):
        return False
    try:
        url = urlsplit(value)
        return (url.scheme in (('https',) if https_only else ('https', 'http')) and bool(url.hostname)
                and url.username is None and url.password is None and (url.port is None or url.port > 0))
    except ValueError:
        return False


def declarations(text):
    clean = []
    for piece in text[:12000].split(';'):
        name, _, value = piece.partition(':')
        name, value = name.strip().lower(), value.strip()
        if name not in PROPERTIES or not VALUE.fullmatch(value):
            continue
        if any(function.lower() not in FUNCTIONS for function in re.findall(r'([\w-]+)\s*\(', value)):
            continue
        clean.append(name + ':' + value)
    return ';'.join(clean)


def stylesheet(text, media_allowed=True):
    text = re.sub(r'/\*.*?\*/', '', text[:65000], flags=re.S)
    rules = []
    for match in re.finditer(r'([^{};]+)\{((?:[^{}]|\{[^{}]*\})*)\}', text):
        selector, value = match[1].strip(), match[2]
        if media_allowed and selector.lower().startswith('@media ') and MEDIA.fullmatch(selector[7:].strip()):
            rules.append(selector + '{' + stylesheet(value, False) + '}')
        elif SELECTOR.fullmatch(selector):
            style = declarations(value)
            if style:
                rules.append(selector + '{' + style + '}')
    return ''.join(rules)


def cid(value):
    return unquote(value).strip().strip('<>').lower()


class MailHTML(HTMLParser):
    def __init__(self, embedded):
        super().__init__(convert_charrefs=True)
        self.embedded = embedded
        self.body = []
        self.css = []
        self.style = False
        self.in_head = False
        self.dropped = []
        self.remote = []

    def handle_starttag(self, tag, pairs):
        if self.dropped:
            if tag == self.dropped[-1]:
                self.dropped.append(tag)
            return
        attrs = {name: value or '' for name, value in pairs}
        if tag in DROP or ('hidden' in attrs and tag not in VOID):
            self.dropped.append(tag)
            return
        if tag == 'style':
            self.style = True
            return
        if tag == 'head':
            self.in_head = True
            return
        if tag == 'body':
            self.in_head = False
            tag = 'div'
        if self.in_head or tag not in TAGS:
            return
        out = {}
        for name in ('alt', 'title', 'class', 'id', 'lang'):
            if name in attrs:
                out[name] = attrs[name][:500]
        for name, options in [('align', ('left', 'center', 'right', 'justify')), ('dir', ('auto', 'ltr', 'rtl')),
                              ('valign', ('top', 'middle', 'bottom', 'baseline'))]:
            if attrs.get(name, '').lower() in options:
                out[name] = attrs[name]
        for name in ('width', 'height', 'border', 'cellpadding', 'cellspacing', 'colspan', 'rowspan', 'span'):
            if re.fullmatch(r'\d{1,4}%?', attrs.get(name, '')):
                out[name] = attrs[name]
        legacy = ';'.join(css + ':' + attrs.get(attr, '') for attr, css in (
            ('bgcolor', 'background-color'), ('color', 'color'), ('text', 'color'), ('face', 'font-family')))
        safe_style = declarations(legacy + ';' + attrs.get('style', ''))
        if safe_style:
            out['style'] = safe_style
        if tag == 'a' and web_url(attrs.get('href', '')):
            out.update(href='#', **{'data-mail-link': attrs['href']})
        if tag == 'img':
            src = attrs.get('src', '')
            if src[:4].lower() == 'cid:':
                if (image := self.embedded.get(cid(src[4:]))) is not None:
                    out['data-mail-cid'] = image
            elif len(self.remote) < 24 and web_url(src, https_only=True):
                if src not in self.remote:
                    self.remote.append(src)
                out['data-mail-image'] = str(self.remote.index(src))
        safe_attrs = ''.join(f' {k}="{html.escape(v, quote=True)}"' for k, v in out.items())
        self.body.append(f'<{tag}{safe_attrs}>')

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if self.dropped:
            if tag == self.dropped[-1]:
                self.dropped.pop()
            return
        if tag == 'style':
            self.style = False
        elif tag == 'head':
            self.in_head = False
        elif tag == 'body':
            self.body.append('</div>')
        elif not self.in_head and tag in TAGS and tag not in VOID:
            self.body.append(f'</{tag}>')

    def handle_data(self, data):
        if not self.dropped:
            if self.style:
                self.css.append(stylesheet(data))
            elif not self.in_head:
                self.body.append(html.escape(data, quote=False))


def format_message(source, message, selected):
    if not source.strip() or len(source) > MAX_SOURCE:
        return None
    # An attached message must not contribute images to the chosen body.
    # Restrict related content to the nearest multipart/related container.
    def ancestors(part):
        if part is selected:
            return [part]
        if part.get_content_maintype() == 'multipart':
            for child in part.iter_parts():
                path = ancestors(child)
                if path:
                    return [part] + path
        return []

    path = ancestors(message)
    scope = next((part for part in reversed(path) if part.get_content_type() == 'multipart/related'), message)
    embedded = {}
    image_data = []
    budget = MAX_EMBEDDED

    def images(part):
        if part.get_content_type() in IMAGE_TYPES:
            yield part
        elif part.get_content_maintype() == 'multipart':
            for child in part.iter_parts():
                yield from images(child)

    # Store each CID only once, even when used multiple times in the document.
    for part in images(scope):
        name = cid(str(part.get('Content-ID') or ''))
        if not name or name in embedded or len(embedded) >= 32:
            continue
        data = part.get_payload(decode=True) or b''
        mime = part.get_content_type()
        if 0 < len(data) <= min(budget, 2_000_000) and IMAGE_TYPES[mime](data):
            budget -= len(data)
            embedded[name] = str(len(image_data))
            image_data.append(f'data:{mime};base64,' + base64.b64encode(data).decode('ascii'))
    parser = MailHTML(embedded)
    parser.feed(source)
    parser.close()
    return {'body': ''.join(parser.body), 'css': ''.join(parser.css), 'remote': parser.remote,
            'embedded': image_data}
