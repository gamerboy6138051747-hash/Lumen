import SwiftUI
import WebKit
import Photos
import UIKit

struct InstagramWebView: UIViewRepresentable {
    @ObservedObject var pageModel: PageModel

    private let homeURL = URL(string: "https://www.instagram.com/")!

    func makeCoordinator() -> Coordinator {
        Coordinator(pageModel: pageModel)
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

        // shield.js (fingerprint protection) and lumen.js (theme, app banners,
        // focus mode, long-press save, haptics) run before Instagram's code.
        let controller = config.userContentController
        for name in ["shield", "lumen"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "js"),
               let js = try? String(contentsOf: url, encoding: .utf8) {
                controller.addUserScript(
                    WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
                )
            }
        }
        controller.add(context.coordinator, name: "lumen")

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

        // Pull to refresh, tinted Lumen violet.
        let refresh = UIRefreshControl()
        refresh.tintColor = UIColor(red: 0.65, green: 0.61, blue: 1.0, alpha: 1)
        refresh.addTarget(context.coordinator,
                          action: #selector(Coordinator.pullToRefresh(_:)),
                          for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        context.coordinator.attach(webView, refresh: refresh)

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // Load exactly once.
        guard !context.coordinator.didStartLoad else { return }
        context.coordinator.didStartLoad = true
        uiView.load(URLRequest(url: homeURL))
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let pageModel: PageModel
        var didStartLoad = false
        var didReportLoaded = false

        private weak var webView: WKWebView?
        private var refresh: UIRefreshControl?
        private var urlObservation: NSKeyValueObservation?
        private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
        private let noticeFeedback = UINotificationFeedbackGenerator()

        // Hosts that stay inside Lumen; any other link opens in Safari.
        private static let insideHosts = ["instagram.com", "cdninstagram.com", "facebook.com",
                                          "fbcdn.net", "fbsbx.com"]

        init(pageModel: PageModel) {
            self.pageModel = pageModel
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

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            webView?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { sender.endRefreshing() }
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            refresh?.endRefreshing()
            // Remember the exact Safari user agent for the DM poller.
            webView.evaluateJavaScript("navigator.userAgent") { result, _ in
                if let ua = result as? String {
                    UserDefaults.standard.set(ua, forKey: "lumenUserAgent")
                }
            }
            guard !didReportLoaded else { return }
            didReportLoaded = true
            DispatchQueue.main.async {
                self.pageModel.pageLoaded = true
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            refresh?.endRefreshing()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            refresh?.endRefreshing()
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

        // MARK: Messages from lumen.js

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            switch type {
            case "tap":
                tapFeedback.impactOccurred(intensity: 0.6)
            case "toggle":
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case "save":
                guard let link = body["url"] as? String, let url = URL(string: link) else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                save(url, isVideo: (body["kind"] as? String) == "video")
            default:
                break
            }
        }

        private func toast(_ text: String) {
            let safe = text.replacingOccurrences(of: "'", with: "\\'")
            webView?.evaluateJavaScript("window.__lumenToast && window.__lumenToast('\(safe)')")
        }

        private func finish(_ ok: Bool, _ message: String) {
            DispatchQueue.main.async {
                self.noticeFeedback.notificationOccurred(ok ? .success : .error)
                self.toast(message)
            }
        }

        // MARK: Save to Photos

        private func save(_ url: URL, isVideo: Bool) {
            toast("Saving…")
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
