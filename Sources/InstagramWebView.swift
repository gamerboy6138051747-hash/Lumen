import SwiftUI
import WebKit

struct InstagramWebView: UIViewRepresentable {
    @ObservedObject var pageModel: PageModel

    private let homeURL = "https://www.instagram.com/"

    func makeCoordinator() -> Coordinator {
        Coordinator(pageModel: pageModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()

        // Reels/videos play inline and autoplay like the real app.
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true

        // The fingerprint shield: injected at document-start, BEFORE any
        // Instagram JavaScript runs, so nothing real ever leaks out.
        if let url = Bundle.main.url(forResource: "shield", withExtension: "js"),
           let js = try? String(contentsOf: url, encoding: .utf8) {
            config.userContentController.addUserScript(
                WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        // Present as mobile Safari: Instagram serves a blank page to the
        // default WKWebView user agent (no "Version/... Safari/..." token).
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // Load exactly once.
        guard !context.coordinator.didStartLoad else { return }
        context.coordinator.didStartLoad = true
        if let url = URL(string: homeURL) {
            uiView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let pageModel: PageModel
        var didStartLoad = false
        var didReportLoaded = false

        init(pageModel: PageModel) {
            self.pageModel = pageModel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !didReportLoaded else { return }
            didReportLoaded = true
            DispatchQueue.main.async {
                self.pageModel.pageLoaded = true
            }
        }

        // Keep target="_blank" links inside the app instead of dropping them.
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.targetFrame == nil,
               let url = navigationAction.request.url,
               url.scheme == "https" || url.scheme == "http" {
                webView.load(URLRequest(url: url))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
