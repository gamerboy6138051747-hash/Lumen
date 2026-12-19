import SwiftUI
import WebKit
import Photos
import UIKit

struct InstagramWebView: UIViewRepresentable {
    @ObservedObject var page: PageModel
    @ObservedObject var settings: LumenSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()

        // Reels/videos play inline and autoplay like the real app.
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true

        // Identify exactly like Safari on this iPhone: WebKit writes the real
        // OS part of the user agent, and we add Safari's own ending to it.
        let safariVersion = UIDevice.current.systemVersion
            .split(separator: ".").prefix(2).joined(separator: ".")
        config.applicationNameForUserAgent = "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
        config.userContentController.add(context.coordinator, name: "lumen")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.overrideUserInterfaceStyle = .dark
        webView.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 16.4, *) { webView.isInspectable = true }

        // Pull to refresh, tinted with the accent colour.
        let refresh = UIRefreshControl()
        refresh.tintColor = settings.accent.uiColor
        refresh.addTarget(context.coordinator,
                          action: #selector(Coordinator.pullToRefresh(_:)),
                          for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        let coordinator = context.coordinator
        coordinator.attach(webView, refresh: refresh)
        page.webView = webView
        coordinator.installScripts(settings)
        coordinator.applied = Coordinator.Snapshot(settings)
        coordinator.applyBlocking(settings.blockTracking) {
            coordinator.startLoading()
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.sync(settings)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        struct Snapshot: Equatable {
            let focus: Bool
            let cards: Bool
            let accent: String
            let block: Bool

            init(_ s: LumenSettings) {
                focus = s.focus
                cards = s.cardFeed
                accent = s.accent.rawValue
                block = s.blockTracking
            }
        }

        let page: PageModel
        var applied: Snapshot?

        private weak var webView: WKWebView?
        private var refresh: UIRefreshControl?
        private var urlObservation: NSKeyValueObservation?
        private var ruleList: WKContentRuleList?
        private var didReportLoaded = false
        private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
        private let noticeFeedback = UINotificationFeedbackGenerator()

        private lazy var scriptSources: [String] = ["shield", "lumen"].compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }

        private static let homeURL = URL(string: "https://www.instagram.com/")!
        // Hosts that stay inside Lumen; any other link opens in Safari.
        private static let insideHosts = ["instagram.com", "cdninstagram.com", "facebook.com",
                                          "fbcdn.net", "fbsbx.com"]

        init(page: PageModel) {
            self.page = page
        }

        func attach(_ webView: WKWebView, refresh: UIRefreshControl) {
            self.webView = webView
            self.refresh = refresh
            // DM threads scroll inside the page; pulling down there should load
            // older messages, not reload the app.
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                guard let self = self else { return }
                let inDMs = view.url?.path.hasPrefix("/direct") ?? false
                view.scrollView.refreshControl = inDMs ? nil : self.refresh
            }
        }

        private func isInside(_ host: String) -> Bool {
            Self.insideHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }

        // MARK: Scripts, settings and blocking

        private func configJSON(_ s: LumenSettings) -> String {
            let cfg: [String: Any] = [
                "focus": s.focus,
                "cards": s.cardFeed,
                "accent": s.accent.css,
                "accent2": s.accent.lightCSS,
                "block": s.blockTracking
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: cfg),
                  let json = String(data: data, encoding: .utf8) else { return "{}" }
            return json
        }

        func installScripts(_ s: LumenSettings) {
            guard let controller = webView?.configuration.userContentController else { return }
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(source: "window.__lumenConfig = \(configJSON(s));",
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true))
            for source in scriptSources {
                controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }

        func sync(_ s: LumenSettings) {
            let now = Snapshot(s)
            guard let old = applied, now != old else { return }
            applied = now
            installScripts(s)
            refresh?.tintColor = s.accent.uiColor
            page.run("window.__lumenApply && window.__lumenApply(\(configJSON(s)))")
            if now.block != old.block {
                applyBlocking(now.block) { [weak self] in self?.webView?.reload() }
            }
        }

        func applyBlocking(_ on: Bool, then done: @escaping () -> Void) {
            guard let controller = webView?.configuration.userContentController else { done(); return }
            controller.removeAllContentRuleLists()
            guard on else { done(); return }
            if let list = ruleList {
                controller.add(list)
                done()
                return
            }
            guard let url = Bundle.main.url(forResource: "blocklist", withExtension: "json"),
                  let rules = try? String(contentsOf: url, encoding: .utf8) else { done(); return }
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "lumen-tracking",
                                                                     encodedContentRuleList: rules) { list, _ in
                DispatchQueue.main.async {
                    if let list = list {
                        self.ruleList = list
                        controller.add(list)
                    }
                    done()
                }
            }
        }

        func startLoading() {
            guard !page.didStartLoad, let webView = webView else { return }
            page.didStartLoad = true
            webView.load(URLRequest(url: page.pendingURL ?? Self.homeURL))
            page.pendingURL = nil
        }

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { sender.endRefreshing() }
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            refresh?.endRefreshing()
            if page.offline { page.offline = false }
            // Remember the exact Safari user agent for the DM poller.
            webView.evaluateJavaScript("navigator.userAgent") { result, _ in
                if let ua = result as? String {
                    UserDefaults.standard.set(ua, forKey: "lumenUserAgent")
                }
            }
            guard !didReportLoaded else { return }
            didReportLoaded = true
            DispatchQueue.main.async {
                self.page.pageLoaded = true
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            refresh?.endRefreshing()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            refresh?.endRefreshing()
            let ns = error as NSError
            let offlineCodes = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                                NSURLErrorDataNotAllowed, NSURLErrorCannotFindHost, NSURLErrorTimedOut]
            if ns.domain == NSURLErrorDomain, offlineCodes.contains(ns.code) {
                page.offline = true
                page.pageLoaded = true
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            let isWeb = url.scheme == "http" || url.scheme == "https"

            // Instagram wraps outside links as l.instagram.com/?u=<real link>.
            if isMainFrame, url.host == "l.instagram.com",
               let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "u" })?.value,
               let real = URL(string: target) {
                UIApplication.shared.open(real)
                decisionHandler(.cancel)
                return
            }

            // Anything outside Instagram opens in Safari.
            if isMainFrame, isWeb, let host = url.host, !isInside(host) {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }

            // Keep target="_blank" Instagram links inside the app.
            if navigationAction.targetFrame == nil, isWeb {
                webView.load(URLRequest(url: url))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                if let host = url.host, !isInside(host) {
                    UIApplication.shared.open(url)
                } else {
                    webView.load(URLRequest(url: url))
                }
            }
            return nil
        }

        // Camera and microphone for posting and voice messages (iOS still
        // asks you the first time).
        func webView(_ webView: WKWebView,
                     requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo,
                     type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(origin.host.hasSuffix("instagram.com") ? .grant : .deny)
        }

        // MARK: Messages from lumen.js

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            switch type {
            case "tap":
                tapFeedback.impactOccurred(intensity: 0.6)
            case "chrome":
                updateChrome(body)
            case "zoom":
                guard let link = body["url"] as? String, let url = URL(string: link) else { return }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                page.zoom = IdentifiedURL(url: url)
            case "share":
                guard let link = body["url"] as? String, let url = URL(string: link) else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                presentShare(url)
            case "save":
                guard let link = body["url"] as? String, let url = URL(string: link) else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                save(url, isVideo: (body["kind"] as? String) == "video")
            default:
                break
            }
        }

        private func updateChrome(_ body: [String: Any]) {
            let bar = body["bar"] as? Bool ?? false
            if page.showNativeBar != bar { page.showNativeBar = bar }
            if let path = body["path"] as? String, page.path != path { page.path = path }
            if let user = body["username"] as? String, !user.isEmpty, page.username != user { page.username = user }
            if let link = body["avatar"] as? String, let url = URL(string: link), page.avatarURL != url {
                page.avatarURL = url
            }
            let dm = (body["dm"] as? NSNumber)?.intValue ?? 0
            if page.dmBadge != dm { page.dmBadge = dm }
        }

        private func presentShare(_ url: URL) {
            guard var top = webView?.window?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = webView
            top.present(sheet, animated: true)
        }

        private func finish(_ ok: Bool, _ message: String) {
            DispatchQueue.main.async {
                self.noticeFeedback.notificationOccurred(ok ? .success : .error)
                self.page.toast(message)
            }
        }

        // MARK: Save to Photos

        private func save(_ url: URL, isVideo: Bool) {
            page.toast("Saving\u{2026}")
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    self.finish(false, "Allow Photos access for Lumen in Settings")
                    return
                }
                URLSession.shared.downloadTask(with: url) { tmp, _, _ in
                    guard let tmp = tmp else {
                        self.finish(false, "Download failed")
                        return
                    }
                    if isVideo {
                        let file = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension("mp4")
                        do {
                            try FileManager.default.moveItem(at: tmp, to: file)
                        } catch {
                            self.finish(false, "Download failed")
                            return
                        }
                        PHPhotoLibrary.shared().performChanges({
                            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: nil)
                        }) { ok, _ in
                            try? FileManager.default.removeItem(at: file)
                            self.finish(ok, ok ? "Saved to Photos" : "Could not save")
                        }
                    } else {
                        guard let data = try? Data(contentsOf: tmp), let image = UIImage(data: data) else {
                            self.finish(false, "Could not read image")
                            return
                        }
                        PHPhotoLibrary.shared().performChanges({
                            _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
                        }) { ok, _ in
                            self.finish(ok, ok ? "Saved to Photos" : "Could not save")
                        }
                    }
                }.resume()
            }
        }
    }
}
