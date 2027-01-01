import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers

enum HTMLDocument {
    static let maximumHeight = 60_000.0

    static func externalURL(_ url: URL?) -> URL? {
        guard let url, url.absoluteString.utf8.count <= 8_192,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              !url.absoluteString.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        return url
    }

    static func safeRemoteImageURL(_ value: String) -> URL? {
        guard value.utf8.count <= 8_192,
              let url = URL(string: value), externalURL(url) != nil,
              url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), !host.hasSuffix("."), host.contains("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"), !host.hasSuffix(".lan"), !host.hasSuffix(".home.arpa"),
              host != "localhost", host != "localhost.localdomain", !host.hasSuffix(".localhost"),
              !isPrivateLiteralHost(host) else { return nil }
        return url
    }

    private static func isPrivateLiteralHost(_ host: String) -> Bool {
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let address = IPv4Address(bare) {
            let b = Array(address.rawValue)
            return b[0] == 0 || b[0] == 10 || b[0] == 127 ||
                (b[0] == 169 && b[1] == 254) ||
                (b[0] == 172 && (16...31).contains(b[1])) ||
                (b[0] == 192 && b[1] == 168) || b[0] >= 224
        }
        guard let address = IPv6Address(bare) else { return false }
        let b = Array(address.rawValue)
        let mappedV4 = b.prefix(10).allSatisfy { $0 == 0 } && b[10] == 0xff && b[11] == 0xff
        if mappedV4 {
            let v4 = Array(b.suffix(4))
            return v4[0] == 0 || v4[0] == 10 || v4[0] == 127 ||
                (v4[0] == 169 && v4[1] == 254) ||
                (v4[0] == 172 && (16...31).contains(v4[1])) ||
                (v4[0] == 192 && v4[1] == 168) || v4[0] >= 224
        }
        return b.allSatisfy { $0 == 0 } || (b.dropLast().allSatisfy { $0 == 0 } && b[15] == 1) ||
            b[0] & 0xfe == 0xfc || (b[0] == 0xfe && b[1] & 0xc0 == 0x80) || b[0] == 0xff
    }

    static func imageSources(_ images: [String: Data]) -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        var remainingPixels = 16_000_000
        for (id, bytes) in images.sorted(by: { $0.key < $1.key }) {
            guard bytes.count <= MIME.maximumInlineImageBytes,
                  let image = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let identifier = CGImageSourceGetType(image) as String?,
                  let type = UTType(identifier),
                  [.png, .jpeg, .gif, .webP].contains(type),
                  let mime = type.preferredMIMEType,
                  let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
                  let width = props[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = props[kCGImagePropertyPixelHeight as String] as? Int,
                  width > 0, height > 0, width <= 4_096, height <= 4_096
            else { continue }
            let frames = CGImageSourceGetCount(image)
            guard frames > 0, width * height <= remainingPixels / frames else { continue }
            remainingPixels -= width * height * frames
            result[id] = ["type": mime, "base64": bytes.base64EncodedString()]
        }
        return result
    }

    static func rules(allowRemoteImages: Bool) -> String {
        let block = #"{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}"#
        let allow = #"{"trigger":{"url-filter":"^https://","resource-type":["image"]},"action":{"type":"ignore-previous-rules"}}"#
        return allowRemoteImages ? "[\(block),\(allow)]" : "[\(block)]"
    }

    static func shell(allowRemoteImages: Bool) -> String {
        let sources = allowRemoteImages ? "blob: https:" : "blob:"
        return """
        <!doctype html>
        <html><head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(sources); style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="referrer" content="no-referrer">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        </head><body><main id="buddha-mail-reader"></main></body></html>
        """
    }

    // The template is inert. Only newly created, allowlisted elements enter the live document.
    static let renderScript = #"""
    const reader = document.getElementById('buddha-mail-reader');
    const template = document.createElement('template');
    template.innerHTML = source;

    const tags = new Set(('a abbr address article aside b bdi bdo big blockquote br caption center cite code col colgroup dd del details div dl dt em figcaption figure font footer h1 h2 h3 h4 h5 h6 header hr i img ins kbd li main mark ol p pre q s samp section small span strike strong sub summary sup table tbody td tfoot th thead tr tt u ul var wbr').split(' '));
    const discard = new Set(('applet audio button embed iframe input math noscript object script select svg template textarea title video').split(' '));
    const attributes = new Set(('align alt aria-hidden aria-label bgcolor border cellpadding cellspacing class colspan color dir face height id lang open role rowspan scope size span start style title valign width').split(' '));
    const blocks = new Set(['html', 'body', 'head']);
    const namespace = 'http://www.w3.org/1999/xhtml';
    const blobs = new Map();
    let count = 0;
    let remote = false;

    function webURL(value) {
        if (!value || value.length > 8192 || !/^https?:\/\//i.test(value)) return null;
        try {
            const url = new URL(value);
            if (url.hostname && !url.username && !url.password) return url;
        } catch {}
        return null;
    }

    function safeImageHost(host) {
        if (host.endsWith('.')) return false;
        host = host.toLowerCase().replace(/^\[|\]$/g, '');
        if (host === 'localhost' || host === 'localhost.localdomain' || host.endsWith('.localhost') ||
            host.endsWith('.local') || host.endsWith('.internal') || host.endsWith('.lan') || host.endsWith('.home.arpa')) return false;
        if (/^\d{1,3}(?:\.\d{1,3}){3}$/.test(host)) {
            const octets = host.split('.').map(Number);
            if (octets.some(n => n > 255)) return false;
            return !(octets[0] === 0 || octets[0] === 10 || octets[0] === 127 ||
                (octets[0] === 169 && octets[1] === 254) ||
                (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) ||
                (octets[0] === 192 && octets[1] === 168) || octets[0] >= 224);
        }
        if (host.includes(':')) return false;
        return host.includes('.');
    }

    function imageURL(value) {
        if (!value) return null;
        if (/^cid:/i.test(value)) {
            let id = value.slice(4);
            try { id = decodeURIComponent(id); } catch {}
            id = id.trim().replace(/^<|>$/g, '').toLowerCase();
            if (!Object.hasOwn(imageSources, id)) return null;
            if (!blobs.has(id)) {
                const image = imageSources[id];
                const bytes = Uint8Array.from(atob(image.base64), byte => byte.charCodeAt(0));
                blobs.set(id, URL.createObjectURL(new Blob([bytes], {type: image.type})));
            }
            return blobs.get(id);
        }
        const url = webURL(value.startsWith('//') ? 'https:' + value : value);
        if (url?.protocol !== 'https:' || !safeImageHost(url.hostname) || (url.port && url.port !== '443')) return null;
        remote = true;
        return allowRemoteImages ? url.href : null;
    }

    function styleText(value) {
        if (value.includes('\\')) return '';
        return value.replace(/url\s*\(\s*(['"]?)(.*?)\1\s*\)/ig, (match, quote, address) => {
            const source = imageURL(address.trim());
            return source ? 'url(' + JSON.stringify(source) + ')' : 'none';
        });
    }

    function append(node, parent, depth) {
        if (++count > 25_000 || depth > 100) throw new Error('Message exceeds rendering limits');
        if (node.nodeType === Node.TEXT_NODE) {
            parent.append(document.createTextNode(node.data));
            return;
        }
        if (node.nodeType !== Node.ELEMENT_NODE || node.namespaceURI !== namespace) return;
        const name = node.localName;
        if (discard.has(name)) return;
        if (name === 'style') {
            const style = document.createElement('style');
            style.media = node.getAttribute('media') ?? '';
            style.textContent = styleText(node.textContent);
            document.head.append(style);
            return;
        }
        if (blocks.has(name) || !tags.has(name)) {
            for (const child of node.childNodes) append(child, parent, depth + 1);
            return;
        }

        const element = document.createElement(name);
        for (const {name: key, value} of node.attributes) {
            if (!attributes.has(key) || value.length > 32_768) continue;
            if (key === 'rowspan' || key === 'colspan' || key === 'span') {
                const span = Number(value);
                if (!Number.isInteger(span) || span < 1 || span > 100) continue;
            }
            element.setAttribute(key, key === 'style' ? styleText(value) : value);
        }
        const background = imageURL(node.getAttribute('background')?.trim());
        if (background) element.style.backgroundImage = 'url(' + JSON.stringify(background) + ')';
        if (name === 'a') {
            const href = node.getAttribute('href')?.trim();
            const url = webURL(href);
            if (url) {
                element.href = url.href;
                element.rel = 'noreferrer noopener';
            }
        } else if (name === 'img') {
            const src = imageURL(node.getAttribute('src')?.trim());
            if (src) {
                element.referrerPolicy = 'no-referrer';
                element.decoding = 'async';
                element.src = src;
            } else {
                const alt = element.getAttribute('alt');
                if (alt) parent.append(document.createTextNode(alt));
                return;
            }
        }
        parent.append(element);
        for (const child of node.childNodes) append(child, element, depth + 1);
    }

    const fragment = document.createDocumentFragment();
    for (const child of template.content.childNodes) append(child, fragment, 0);
    const layout = document.createElement('style');
    layout.textContent = `
        :root { color-scheme: light dark; }
        html, body { margin: 0 !important; padding: 0 !important; }
        body { background-color: Canvas; color: CanvasText; font: 16px/1.45 -apple-system, sans-serif; }
        #buddha-mail-reader {
            display: flow-root !important; position: relative !important;
            margin: 0 !important; padding: 0 !important; width: auto !important;
            min-width: 0 !important; max-width: 100% !important;
            height: auto !important; min-height: 0 !important; max-height: none !important;
            overflow-wrap: anywhere; overflow-x: clip; isolation: isolate;
        }
        #buddha-mail-reader :where(div, section, article, header, footer, table, td, th, p, img, figure, pre) {
            box-sizing: border-box;
            max-width: 100% !important; min-width: 0 !important;
        }
        #buddha-mail-reader img { height: auto !important; }
        #buddha-mail-reader pre { white-space: pre-wrap !important; }
        @media (max-width: 680px) {
            #buddha-mail-reader table { width: 100% !important; }
            #buddha-mail-reader td, #buddha-mail-reader th { white-space: normal !important; overflow-wrap: anywhere !important; }
        }
    `;
    document.head.append(layout);
    reader.style.setProperty('zoom', String(textScale), 'important');
    reader.append(fragment);
    const measure = () => Math.ceil(reader.getBoundingClientRect().height);
    const observer = new ResizeObserver(() => window.webkit.messageHandlers.buddhaMailHeight?.postMessage(measure()));
    if (window.webkit?.messageHandlers?.buddhaMailHeight) observer.observe(reader);
    return {height: measure(), hasRemoteImages: remote};
    """#
}
