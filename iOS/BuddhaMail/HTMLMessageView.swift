import SwiftUI
import WebKit

struct HTMLMessageBody: View {
    @EnvironmentObject private var store: InboxStore
    let messageID: String
    let html: String
    let inlineImages: [String: Data]
    let plain: String
    let remoteImagePolicy: RemoteImagePolicy
    let openLink: (URL) -> Void

    @ScaledMetric(relativeTo: .body) private var textScale = 1.0
    @State private var showText = false
    @State private var grantedForPolicy: RemoteImagePolicy?
    @State private var confirmLoad = false
    @State private var hasRemoteImages = false
    @State private var failed = false
    @State private var height: CGFloat = 0

    private var remoteImagesAllowed: Bool {
        let override: Bool? = store.hiddenRemoteImages.contains(messageID) ? false : grantedForPolicy == remoteImagePolicy ? true : nil
        return remoteImagePolicy.allows(override)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { controls }
                VStack(alignment: .leading, spacing: 8) { controls }
            }
            .font(.subheadline)

            if showText || failed {
                if failed { Text("HTML couldn’t be displayed.").font(.footnote).foregroundStyle(.secondary) }
                Text(verbatim: plain.isEmpty ? "No message text." : plain)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HTMLWebView(
                    html: html, inlineImages: inlineImages, allowRemoteImages: remoteImagesAllowed,
                    textScale: min(3, max(0.85, textScale)),
                    openLink: openLink,
                    updateHeight: { height = $0 },
                    updateRemoteImages: { hasRemoteImages = $0 },
                    onFailure: { failed = true }
                )
                .id(remoteImagesAllowed)
                .frame(height: max(1, height))
                .opacity(height > 0 ? 1 : 0)
                .accessibilityHidden(height <= 0)
                if height <= 0 { ProgressView("Rendering message…").font(.footnote) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: remoteImagePolicy) { _, _ in grantedForPolicy = nil }
        .alert("Load remote images?", isPresented: $confirmLoad) {
            Button("Load images") {
                guard remoteImagePolicy == .manual || remoteImagePolicy == .automatic else { return }
                height = 0
                store.setRemoteImagesHidden(false, for: messageID)
                grantedForPolicy = remoteImagePolicy
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Loading images in this message can tell the sender you’ve opened it.")
        }
    }

    @ViewBuilder private var controls: some View {
        Button(showText || failed ? "Show HTML" : "Show as text") {
            if failed {
                failed = false
                height = 0
            } else {
                showText.toggle()
                height = 0
            }
        }
        if (remoteImagePolicy == .manual || remoteImagePolicy == .automatic) && hasRemoteImages && !showText && !failed {
            Button(remoteImagesAllowed ? "Hide remote images" : "Load remote images") {
                if remoteImagesAllowed {
                    height = 0
                    store.setRemoteImagesHidden(true, for: messageID)
                    grantedForPolicy = nil
                } else {
                    confirmLoad = true
                }
            }
        }
    }
}

private struct HTMLWebView: UIViewRepresentable {
    let html: String
    let inlineImages: [String: Data]
    let allowRemoteImages: Bool
    let textScale: Double
    let openLink: (URL) -> Void
    let updateHeight: (CGFloat) -> Void
    let updateRemoteImages: (Bool) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = []
        config.userContentController.add(coordinator, contentWorld: coordinator.world, name: "buddhaMailHeight")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = coordinator
        view.allowsLinkPreview = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        coordinator.prepare(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        let previousScale = coordinator.parent.textScale
        coordinator.parent = self
        if previousScale != textScale && coordinator.rendered {
            view.callAsyncJavaScript(
                "document.getElementById('buddha-mail-reader').style.setProperty('zoom', String(scale), 'important');",
                arguments: ["scale": textScale], in: nil, in: coordinator.world, completionHandler: nil
            )
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.active = false
        coordinator.task?.cancel()
        coordinator.timeout?.cancel()
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "buddhaMailHeight", contentWorld: coordinator.world)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: HTMLWebView
        let world = WKContentWorld.world(name: "BuddhaMailMessageReader")
        var active = true
        var rendered = false
        var task: Task<Void, Never>?
        var timeout: Task<Void, Never>?
        private var expectedNavigation: WKNavigation?
        private var awaitingShell = false

        init(_ parent: HTMLWebView) { self.parent = parent }

        func prepare(_ view: WKWebView) {
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self, self.active, !self.rendered else { return }
                self.parent.onFailure()
            }
            task = Task { [weak self, weak view] in
                guard let self, let view else { return }
                let allowRemote = self.parent.allowRemoteImages
                do {
                    let list = try await WKContentRuleListStore.default().compileContentRuleList(
                        forIdentifier: allowRemote ? "BuddhaMailEmailImages-v1" : "BuddhaMailEmailOffline-v1",
                        encodedContentRuleList: HTMLDocument.rules(allowRemoteImages: allowRemote)
                    )
                    guard self.active, !Task.isCancelled else { return }
                    guard let list else { self.parent.onFailure(); return }
                    view.configuration.userContentController.add(list)
                    self.awaitingShell = true
                    self.expectedNavigation = view.loadHTMLString(HTMLDocument.shell(allowRemoteImages: allowRemote), baseURL: nil)
                    if self.expectedNavigation == nil { self.parent.onFailure() }
                } catch {
                    if self.active && !Task.isCancelled { self.parent.onFailure() }
                }
            }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if awaitingShell, action.targetFrame?.isMainFrame == true,
               action.navigationType == .other, action.request.url?.absoluteString == "about:blank" {
                awaitingShell = false
                return .allow
            }
            if active, action.navigationType == .linkActivated, let url = HTMLDocument.externalURL(action.request.url) {
                parent.openLink(url)
            }
            return .cancel
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            guard active, navigation === expectedNavigation else { return }
            expectedNavigation = nil
            view.callAsyncJavaScript(
                HTMLDocument.renderScript,
                arguments: [
                    "source": parent.html,
                    "imageSources": HTMLDocument.imageSources(parent.inlineImages),
                    "textScale": parent.textScale,
                    "allowRemoteImages": parent.allowRemoteImages
                ],
                in: nil, in: world
            ) { [weak self] result in
                guard let self, self.active else { return }
                guard case .success(let value) = result,
                      let metrics = value as? [String: Any], let height = metrics["height"] as? Double
                else {
                    self.parent.onFailure()
                    return
                }
                self.rendered = true
                self.timeout?.cancel()
                self.receiveHeight(height)
                self.parent.updateRemoteImages(metrics["hasRemoteImages"] as? Bool ?? false)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard active, message.name == "buddhaMailHeight", message.frameInfo.isMainFrame,
                  let height = message.body as? Double else { return }
            receiveHeight(height)
        }

        private func receiveHeight(_ measurement: Double) {
            guard measurement.isFinite, (0...HTMLDocument.maximumHeight).contains(measurement) else {
                parent.onFailure()
                return
            }
            parent.updateHeight(CGFloat(max(1, measurement)))
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if active, navigation === expectedNavigation { parent.onFailure() }
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if active, navigation === expectedNavigation { parent.onFailure() }
        }

        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            if active { parent.onFailure() }
        }
    }
}
