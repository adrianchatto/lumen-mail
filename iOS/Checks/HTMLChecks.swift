import AppKit
import Foundation
import Network
import WebKit

private struct HTMLCheckFailure: Error, CustomStringConvertible {
    let description: String
}

private func verify(_ condition: Bool, _ description: String) throws {
    guard condition else { throw HTMLCheckFailure(description: description) }
    print("PASS", description)
}

@main struct HTMLChecks {
    private static let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+b+YUAAAAASUVORK5CYII="

    @MainActor static func main() async {
        _ = NSApplication.shared
        do {
            let message = try mimeChecks()
            try await webChecks(message)
        } catch {
            print("FAIL", error)
            exit(1)
        }
    }

    private static func mimeChecks() throws -> Message {
        let fixture = """
        Subject: Receipt
        Content-Type: multipart/mixed; boundary=mix

        --mix
        Content-Type: multipart/alternative; boundary=alt

        --alt
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        Order total =C2=A312.50
        A string with an embedded --alt delimiter
        --alt-suffix
        --alt
        Content-Type: multipart/related;
          boundary="linked"; start="<body@EXAMPLE.test>"

        --linked
        Content-ID: <LOGO@EXAMPLE.test>
        Content-Type: image/png; name="logo.png"
        Content-Disposition: inline; filename="logo.png"
        Content-Transfer-Encoding: base64

        \(png)
        --linked
        Content-ID: <body@example.test>
        Content-Type: text/html; charset=utf-8

        <table width="760"><tr><td>Receipt</td><td>£12.50</td></tr></table>
        <img src="cid:LOGO%40example.test" alt="Logo">
        <a class="button" href="https://example.test/receipt?a=1&amp;b=2">View receipt</a>
        --linked--
        --alt--
        --mix
        Content-ID: <saved@example.test>
        Content-Type: image/png; name="download.png"
        Content-Disposition: attachment; filename*=utf-8''Download%20me.png
        Content-Transfer-Encoding: base64

        \(png)
        --mix--
        """
        let data = Data(fixture.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        func parse(_ data: Data, partial: Bool = false) -> Message {
            MIME.parse(data, folder: .inbox, uid: 14, validity: 22, flags: "\\Flagged", partial: partial)
        }
        let full = parse(data)
        try verify(full.body == "Order total £12.50\nA string with an embedded --alt delimiter\n--alt-suffix",
                   "Original plain alternative survives MIME decoding and boundary lookalikes")
        try verify(full.htmlBody?.contains("View receipt") == true && full.flagged && !full.read,
                   "Related HTML selected by start Content-ID without changing unread state")
        try verify(full.inlineImages.count == 1 && full.inlineImages["logo@example.test"] == Data(base64Encoded: png)
                   && full.files.map(\.name) == ["Download me.png"] && full.files.first?.bytes == Data(base64Encoded: png),
                   "Named inline CID and CID-bearing file attachment stay separate")
        let partial = parse(Data(data.prefix(data.count - 250)), partial: true)
        try verify(partial.body == full.body && partial.htmlBody == nil && partial.inlineImages.isEmpty && !partial.read,
                   "Partial data only exposes the plain preview")
        let badRoot = Data(fixture.replacingOccurrences(of: "start=\"<body@EXAMPLE.test>\"", with: "start=\"<missing>\"").utf8)
        try verify(parse(badRoot).htmlBody?.contains("View receipt") == true, "Missing related root falls back to the first body representation")
        let htmlOnly = parse(Data("Content-Type: text/html\n\n<p>HTML &amp; text</p>".utf8))
        try verify(htmlOnly.body == "HTML & text" && htmlOnly.htmlBody != nil,
                   "HTML-only messages still supply searchable text and quoted replies")
        let oversized = parse(Data(("Content-Type: text/html\n\n<p>" + String(repeating: "x", count: MIME.maximumHTMLBytes) + "</p>").utf8))
        try verify(oversized.htmlBody == nil && !oversized.body.isEmpty, "Oversized HTML falls back to text")
        return full
    }

    @MainActor private static func webChecks(_ message: Message) async throws {
        let probe = try LoopbackProbe()
        let port = try await probe.port()
        let remote = "http://127.0.0.1:\(port)/"
        let secureRemote = "https://cdn.example.test"
        let page = try await TestPage(allowRemoteImages: false)
        let shellURL = try await page.load(HTMLDocument.shell(allowRemoteImages: false))
        try verify(shellURL == "about:blank", "WebKit identifies the local shell as about:blank")
        let stress = """
        <html><head>
        <base href="\(remote)">
        <meta http-equiv="refresh" content="0;url=\(remote)refresh">
        <link rel="stylesheet" href="\(remote)stylesheet">
        <link rel="preload" as="image" href="\(remote)preload">
        <style>
        @import url(\(remote)import);
        .tracked { background-image: url(\(secureRemote)/background); }
        .button { background-color: rgb(30, 80, 150); }
        </style></head><body>
        \(message.htmlBody ?? "")
        <img src="\(secureRemote)/img" srcset="\(remote)srcset 1x" onclick="window.senderRan = true" alt="Remote image">
        <div class="tracked" style="list-style-image:url(\(remote)list)">Message</div>
        <picture><source srcset="\(remote)picture"><img src="cid:missing" alt="Missing logo"></picture>
        <iframe src="\(remote)frame"></iframe>
        <svg><image href="\(remote)svg"/></svg>
        <script>window.senderRan = true; fetch('\(remote)script')</script>
        <form action="\(remote)form"><input><button>Submit</button></form>
        <a href="java&#x73;cript:alert(1)" ping="\(remote)ping">Bad link</a>
        <a href="https://fake.test@example.test/">Credential-shaped link</a>
        </body></html>
        """
        let images = HTMLDocument.imageSources(message.inlineImages)
        try verify(images.count == 1, "The local image decoder accepts the CID PNG")
        let output = try await page.render(html: stress, images: images)
        try verify(output["hasRemoteImages"] as? Bool == true && (output["height"] as? Double ?? 0) > 0,
                   "Trusted WebKit renderer lays out the receipt and detects remote imagery")
        try await Task.sleep(for: .milliseconds(700))
        let inspection = try await page.view.evaluateJavaScript("""
            ({
                count: document.images.length,
                loaded: document.images[0]?.naturalWidth,
                href: document.querySelector('a[href]')?.href,
                hrefCount: document.querySelectorAll('a[href]').length,
                dangerous: document.querySelectorAll('base, meta[http-equiv=refresh], iframe, script, form, [onclick], [ping], [srcset], svg').length,
                script: Boolean(window.senderRan),
                table: document.querySelector('table').getBoundingClientRect().width,
                viewport: document.documentElement.clientWidth,
                color: getComputedStyle(document.querySelector('.button')).backgroundColor
            })
            """) as? [String: Any]
        try verify(inspection?["count"] as? Int == 1 && inspection?["loaded"] as? Int == 1,
                   "Only the local CID image reaches the live document")
        try verify(inspection?["href"] as? String == "https://example.test/receipt?a=1&b=2"
                   && inspection?["hrefCount"] as? Int == 1 && inspection?["dangerous"] as? Int == 0
                   && inspection?["script"] as? Bool == false,
                   "Only the validated receipt link survives, with scripts and active markup stripped")
        let table = inspection?["table"] as? Double ?? .infinity
        let viewport = inspection?["viewport"] as? Double ?? 0
        try verify(table <= viewport + 1 && inspection?["color"] as? String == "rgb(30, 80, 150)",
                   "Wide receipt fits the phone-width viewport and keeps button styling")
        let large = try await page.view.evaluateJavaScript("""
            (() => {
                const reader = document.getElementById('buddha-mail-reader');
                const before = reader.getBoundingClientRect().height;
                reader.style.setProperty('zoom', '1.75', 'important');
                return reader.getBoundingClientRect().height > before &&
                    document.querySelector('table').getBoundingClientRect().width <= document.documentElement.clientWidth + 1;
            })()
            """) as? Bool
        try verify(large == true, "Larger text increases the layout height without widening the receipt")
        _ = try await page.view.evaluateJavaScript("document.querySelector('.button').click()")
        for _ in 0..<10 where page.requestedLink == nil { try await Task.sleep(for: .milliseconds(50)) }
        try verify(page.requestedLink?.absoluteString == "https://example.test/receipt?a=1&b=2"
                   && page.view.url?.absoluteString == "about:blank",
                   "Receipt button hands its link to the native delegate and stays in the reader")
        try verify(probe.connections == 0, "Sender HTML and CSS produced zero HTTP or HTTPS loopback requests")
        // A positive control checks that the observer would see a WebKit request.
        let control = WKWebView(frame: .zero)
        control.load(URLRequest(url: URL(string: remote + "control")!))
        for _ in 0..<20 where probe.connections == 0 { try await Task.sleep(for: .milliseconds(100)) }
        try verify(probe.connections > 0, "Unrestricted WebKit positive control reaches the loopback observer")

        let optIn = try await TestPage(allowRemoteImages: true)
        _ = try await optIn.load(HTMLDocument.shell(allowRemoteImages: true))
        _ = try await optIn.render(html: """
            <img alt="Secure image" src="\(secureRemote)/opt-in">
            <img alt="Private image" src="https://127.0.0.1/private">
            <img alt="Local image" src="https://printer.local/image">
            <img alt="Insecure image" src="\(remote)insecure">
            <link rel="stylesheet" href="\(secureRemote)/stylesheet">
            """, images: [:], allowRemoteImages: true)
        let optSources = try await optIn.view.evaluateJavaScript("Array.from(document.images, image => image.src)") as? [String]
        try verify(optSources == [secureRemote + "/opt-in"], "Approved HTTPS image URLs include CDN hosts and reject private, local and insecure hosts")
        let darkPage = try await TestPage(allowRemoteImages: false)
        darkPage.view.appearance = NSAppearance(named: .darkAqua)
        _ = try await darkPage.load(HTMLDocument.shell(allowRemoteImages: false))
        _ = try await darkPage.render(html: "<p>Dark-mode receipt</p>", images: [:])
        let dark = try await darkPage.view.evaluateJavaScript("""
            window.matchMedia('(prefers-color-scheme: dark)').matches &&
                getComputedStyle(document.body).color !== getComputedStyle(document.body).backgroundColor
            """) as? Bool
        try verify(dark == true, "Dark appearance applies a contrasting default text and canvas")
        try verify(HTMLDocument.externalURL(URL(string: "https://example.test/path")) != nil
                   && HTMLDocument.externalURL(URL(string: "https://user@example.test/path")) == nil
                   && HTMLDocument.externalURL(URL(string: "file:///etc/passwd")) == nil, "Native link validation rejects credentials and non-web schemes")
        try verify(HTMLDocument.safeRemoteImageURL("https://cdn.example.test/image.webp") != nil
                   && HTMLDocument.safeRemoteImageURL("http://cdn.example.test/image.webp") == nil
                   && HTMLDocument.safeRemoteImageURL("https://127.0.0.1/image.png") == nil
                   && HTMLDocument.safeRemoteImageURL("https://[::1]/image.png") == nil
                   && HTMLDocument.safeRemoteImageURL("https://printer.local/image.png") == nil,
                   "Remote image URL validation accepts HTTPS CDN hosts and rejects local and private addresses")
    }
}

@MainActor private final class TestPage: NSObject, WKNavigationDelegate {
    let view: WKWebView
    private let world = WKContentWorld.world(name: "BuddhaMailChecks")
    private var loaded: CheckedContinuation<String, Error>?
    private(set) var requestedLink: URL?

    init(allowRemoteImages: Bool) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let rules = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "BuddhaMailChecks-\(allowRemoteImages)",
            encodedContentRuleList: HTMLDocument.rules(allowRemoteImages: allowRemoteImages)
        )
        guard let rules else { throw HTMLCheckFailure(description: "Could not compile filtering rules") }
        config.userContentController.add(rules)
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 350, height: 600), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    func load(_ html: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            loaded = continuation
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == true, action.navigationType == .other,
           action.request.url?.absoluteString == "about:blank", loaded != nil { return .allow }
        if action.navigationType == .linkActivated { requestedLink = HTMLDocument.externalURL(action.request.url) }
        return .cancel
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume(returning: view.url?.absoluteString ?? "")
        loaded = nil
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error)
        loaded = nil
    }

    func render(html: String, images: [String: [String: String]], allowRemoteImages: Bool = false) async throws -> [String: Any] {
        let result = try await view.callAsyncJavaScript(
            HTMLDocument.renderScript,
            arguments: ["source": html, "imageSources": images, "textScale": 1.0, "allowRemoteImages": allowRemoteImages],
            in: nil, contentWorld: world
        )
        guard let metrics = result as? [String: Any] else { throw HTMLCheckFailure(description: "Invalid layout metrics") }
        return metrics
    }
}

private final class LoopbackProbe: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var count = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    deinit { listener.cancel() }

    var connections: Int { lock.withLock { count } }

    func port() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                self.lock.withLock { self.count += 1 }
                connection.cancel()
            }
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port!.rawValue)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: DispatchQueue(label: "HTML loopback request counter"))
        }
    }
}
