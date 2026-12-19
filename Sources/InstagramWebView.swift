import SwiftUI
import WebKit
import Photos
import UIKit

/// Keeps one live Instagram page per tab (like the real app keeps each tab
/// alive), so switching tabs is instant and keeps your place. A hidden page
/// feeds reel data to the native reels player.
struct InstagramWebView: UIViewRepresentable {
    @ObservedObject var page: PageModel
    @ObservedObject var settings: LumenSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page)
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        context.coordinator.setUp(container: container, settings: settings)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.sync(settings)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
        struct Snapshot: Equatable {
            let focus: Bool
            let cards: Bool
            let accent: String
            let block: Bool
            let theme: String

            init(_ s: LumenSettings) {
                theme = s.theme.rawValue
                focus = s.focus
                cards = s.cardFeed
                accent = s.accent.rawValue
                block = s.blockTracking
            }
        }

        let page: PageModel
        var applied: Snapshot?

        private weak var container: UIView?
        private let config = WKWebViewConfiguration()
        private var tabs: [String: WKWebView] = [:]
        private var refreshes: [String: UIRefreshControl] = [:]
        private var observations: [NSKeyValueObservation] = []
        private var loaded = Set<String>()
        private var activeID = "home"
        private var ruleList: WKContentRuleList?
        private var didReportLoaded = false
        private var panStart: CGPoint = .zero
        /// Whether Instagram's comment or share sheet is open on Reels.
        private var reelsSheetOpen = false
        /// Status bar height above the full-screen reels page.
        private var reelsTop: CGFloat = 0
        private var lastMoreReels = Date.distantPast
        private var actQueue: [(code: String, kind: String, want: Bool)] = []
        private var actBusy = false
        private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
        private let noticeFeedback = UINotificationFeedbackGenerator()

        private lazy var actionWebView: WKWebView = {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            webView.navigationDelegate = self
            return webView
        }()

        private lazy var scriptSources: [String] = ["shield", "lumen"].compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }

        private static let base = "https://www.instagram.com"

        /// Override's Rajdhani for Instagram's own text. The page gets the font
        /// as data (nothing is downloaded), so Instagram's page rules allow it.
        private static let fontScript: String? = {
            var parts: [String] = []
            for (file, weight) in [("Rajdhani-Medium", "500"), ("Rajdhani-SemiBold", "600"), ("Rajdhani-Bold", "700")] {
                guard let url = Bundle.main.url(forResource: file, withExtension: "ttf"),
                      let data = try? Data(contentsOf: url) else { continue }
                parts.append("['\(weight)','\(data.base64EncodedString())']")
            }
            guard !parts.isEmpty else { return nil }
            return "(function () { try { [" + parts.joined(separator: ",") + "].forEach(function (f) {" +
                " var b = atob(f[1]), u = new Uint8Array(b.length);" +
                " for (var i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);" +
                " var face = new FontFace('LumenRaj', u.buffer, { weight: f[0] });" +
                " document.fonts.add(face); face.load(); }); } catch (e) {} })();"
        }()
        // Hosts that stay inside Lumen; any other link opens in Safari.
        private static let insideHosts = ["instagram.com", "cdninstagram.com", "facebook.com",
                                          "fbcdn.net", "fbsbx.com"]

        init(page: PageModel) {
            self.page = page
        }

        // MARK: Setup

        func setUp(container: UIView, settings: LumenSettings) {
            self.container = container

            // Reels/videos play inline and autoplay like the real app.
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            config.preferences.isElementFullscreenEnabled = true
            // Identify exactly like Safari on this iPhone.
            let safariVersion = UIDevice.current.systemVersion
                .split(separator: ".").prefix(2).joined(separator: ".")
            config.applicationNameForUserAgent = "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
            config.userContentController.add(self, name: "lumen")
            installScripts(settings)
            applied = Snapshot(settings)

            page.onSelectTab = { [weak self] id, path in self?.select(id, path: path) }
            page.onOpen = { [weak self] url in self?.open(url) }
            page.onInboxMore = { [weak self] in
                self?.tabs["dm"]?.evaluateJavaScript("window.__lumenInboxMore && window.__lumenInboxMore()")
            }
            page.onSaveVideo = { [weak self] url in self?.save(url, isVideo: true) }
            page.onShare = { [weak self] url in self?.presentShare(url) }
            page.makeSheetWebView = { [weak self] in self?.makeSheetWebView() ?? WKWebView() }

            NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                                   name: UIApplication.didReceiveMemoryWarningNotification,
                                                   object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(inboxChanged),
                                                   name: InboxStore.didChange, object: nil)

            applyBlocking(settings.blockTracking) { [weak self] in
                guard let self = self else { return }
                self.page.didStartLoad = true
                if let url = self.page.pendingURL {
                    self.page.pendingURL = nil
                    self.open(url)
                } else {
                    self.select("home", path: "/")
                }
            }
        }

        private func style(_ webView: WKWebView) {
            webView.navigationDelegate = self
            webView.uiDelegate = self
            webView.allowsBackForwardNavigationGestures = true
            webView.allowsLinkPreview = false
            webView.isOpaque = false
            webView.backgroundColor = .black
            // No white behind swipe-back or before the page draws.
            webView.underPageBackgroundColor = .black
            webView.scrollView.backgroundColor = .black
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            webView.overrideUserInterfaceStyle = .dark
            if #available(iOS 16.4, *) { webView.isInspectable = true }
        }

        private func makeTab(_ id: String, url: URL) -> WKWebView {
            let bounds = container?.bounds ?? .zero
            let webView: WKWebView = id == "reels"
                ? FullBleedWebView(frame: bounds, configuration: config)
                : WKWebView(frame: bounds, configuration: config)
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            style(webView)

            if id == "reels" {
                // Reels fill the screen: from behind the status bar down to the
                // home indicator. The menu bar hides here; swipe sideways to leave.
                let top = container?.window?.safeAreaInsets.top ?? 0
                reelsTop = top
                webView.frame = CGRect(x: 0, y: -top, width: bounds.width,
                                       height: bounds.height + top)
                webView.allowsBackForwardNavigationGestures = false
            }
            // Swipe sideways anywhere to move between tabs. The page still gets
            // every touch, so scrolling and taps are untouched.
            let pan = UIPanGestureRecognizer(target: self, action: #selector(tabPan(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            webView.addGestureRecognizer(pan)
            do {
                let refresh = UIRefreshControl()
                refresh.tintColor = LumenSettings.shared.accent.uiColor
                refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
                webView.scrollView.refreshControl = refresh
                refreshes[id] = refresh
                // DM threads scroll inside the page; pulling down there should
                // load older messages, not reload the tab.
                observations.append(webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                    guard let self = self else { return }
                    let path = view.url?.path ?? ""
                    // Chats and reels scroll inside the page: no pull-to-refresh there.
                    let inDMs = path.hasPrefix("/direct") || path.hasPrefix("/reel")
                    view.scrollView.refreshControl = inDMs ? nil : self.refreshes[id]
                    if id == "reels" { self.layoutReels() }
                })
                webView.isHidden = true
                container?.addSubview(webView)
            }
            tabs[id] = webView
            webView.load(URLRequest(url: url))
            return webView
        }

        private func makeSheetWebView() -> WKWebView {
            let webView = WKWebView(frame: .zero, configuration: config)
            style(webView)
            return webView
        }

        private func tabID(of webView: WKWebView) -> String? {
            tabs.first(where: { $0.value === webView })?.key
        }

        // MARK: Tabs

        func select(_ id: String, path: String) {
            if id == "reels", activeID == "reels", let reels = tabs["reels"] {
                // Tapping Reels again loads a fresh batch, like the real app.
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                reels.load(URLRequest(url: URL(string: Self.base + "/reels/")!))
                return
            }
            if id == activeID, let current = tabs[id], loaded.contains(id) {
                // Tapping the open tab goes back to its top level, then scrolls up.
                current.evaluateJavaScript("window.__lumenGo && window.__lumenGo(\(PageModel.jsString(path)))")
                return
            }
            let webView = tabs[id] ?? makeTab(id, url: URL(string: Self.base + path)!)
            activate(id, webView, fallbackPath: path)
        }

        private func activate(_ id: String, _ webView: WKWebView, fallbackPath: String) {
            let previous = activeID
            activeID = id
            page.activeTab = id
            page.webView = webView
            page.tabLoading = !loaded.contains(id)
            if let current = webView.url?.path, !current.isEmpty {
                page.path = current
            } else {
                page.path = fallbackPath
            }
            page.barHidden = false
            if id == "reels" { layoutReels() }
            if page.tabLoading {
                // Never leave a tab stuck behind the loading screen.
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self = self, self.activeID == id else { return }
                    self.page.tabLoading = false
                }
            }
            if id == "reels", !UserDefaults.standard.bool(forKey: "lumen.reelsHint") {
                UserDefaults.standard.set(true, forKey: "lumen.reelsHint")
                page.showNotice("Swipe sideways to switch tabs")
            }
            // Glide between tabs: the new page slides in and fades up while a
            // snapshot of the old one drifts the other way and fades out.
            let old = previous != id ? tabs[previous] : nil
            let snap = old?.isHidden == false ? old?.snapshotView(afterScreenUpdates: false) : nil
            for (key, other) in tabs where key != id {
                other.isHidden = true
            }
            webView.isHidden = false
            container?.bringSubviewToFront(webView)
            if let snap = snap, let old = old, let container = container {
                snap.frame = old.frame
                container.insertSubview(snap, belowSubview: webView)
                let order = ["home", "explore", "reels", "dm", "me"]
                let forward = (order.firstIndex(of: id) ?? 0) >= (order.firstIndex(of: previous) ?? 0)
                let shift: CGFloat = forward ? 28 : -28
                webView.alpha = 0
                webView.transform = CGAffineTransform(translationX: shift, y: 0)
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0.5,
                               options: [.allowUserInteraction, .beginFromCurrentState]) {
                    webView.alpha = 1
                    webView.transform = .identity
                    snap.alpha = 0
                    snap.transform = CGAffineTransform(translationX: -shift * 0.5, y: 0).scaledBy(x: 0.985, y: 0.985)
                } completion: { _ in
                    snap.removeFromSuperview()
                }
            } else {
                webView.alpha = 1
                webView.transform = .identity
            }
            if previous != id, let old = tabs[previous] {
                old.evaluateJavaScript("window.__lumenSetActive && window.__lumenSetActive(false)")
            }
            webView.evaluateJavaScript("window.__lumenSetActive && window.__lumenSetActive(true)")
        }

        func open(_ url: URL) {
            let id = url.path.hasPrefix("/direct") ? "dm" : "home"
            if let webView = tabs[id] {
                webView.load(URLRequest(url: url))
                activate(id, webView, fallbackPath: url.path)
            } else {
                activate(id, makeTab(id, url: url), fallbackPath: url.path)
            }
        }

        /// Sends Lumen's pins, hidden chats and categories to the real inbox.
        private func pushInbox() {
            tabs["dm"]?.evaluateJavaScript("window.__lumenInboxState && window.__lumenInboxState(\(InboxStore.shared.stateJSON()))")
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// Swipe right for the tab on the left, left for the tab on the right:
        /// a sideways drag of ~60pt, or a quick ~30pt flick. Swipes that start
        /// at the screen edge (back), on photo carousels, sideways lists or an
        /// open sheet are left to Instagram.
        @objc private func tabPan(_ pan: UIPanGestureRecognizer) {
            guard let web = pan.view as? WKWebView, web === tabs[activeID] else { return }
            switch pan.state {
            case .began:
                panStart = pan.location(in: web)
            case .ended:
                let move = pan.translation(in: web)
                let speed = pan.velocity(in: web)
                guard abs(move.x) > abs(move.y) * 1.6,
                      abs(move.x) > 60 || (abs(move.x) > 30 && abs(speed.x) > 450) else { return }
                let start = panStart
                let toLeft = move.x > 0
                if activeID == "reels" && page.reelsFullScreen {
                    // Decided right here, without asking the busy reels page,
                    // so a swipe never gets stuck there.
                    if !reelsSheetOpen {
                        swipeTab(toLeft: toLeft)
                    } else if toLeft && start.x < 44 {
                        // A way out of a share or comment sheet: swipe in from the left edge.
                        web.evaluateJavaScript("window.__lumenCloseSheet && window.__lumenCloseSheet()")
                    }
                    return
                }
                if start.x < 22 || start.x > web.bounds.width - 22 { return }
                let js = "window.__lumenCanSwipe ? window.__lumenCanSwipe(\(Int(start.x)), \(Int(start.y))) : true"
                web.evaluateJavaScript(js) { [weak self] ok, _ in
                    guard let self = self, web === self.tabs[self.activeID], (ok as? Bool) != false else { return }
                    self.swipeTab(toLeft: toLeft)
                }
            default:
                break
            }
        }

        private func swipeTab(toLeft: Bool) {
            var order = ["home"]
            if !LumenSettings.shared.focus { order += ["explore", "reels"] }
            order.append("dm")
            if page.username != nil { order.append("me") }
            guard let i = order.firstIndex(of: activeID) else { return }
            let j = toLeft ? i - 1 : i + 1
            guard order.indices.contains(j) else { return }
            let id = order[j]
            let paths = ["home": "/", "explore": "/explore/", "reels": "/reels/", "dm": "/direct/inbox/"]
            let path = paths[id] ?? "/\(page.username ?? "")/"
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            page.selectTab(id, path: path)
        }

        /// Reels fill the screen (behind the clock, no menu bar) only while
        /// you're watching reels with no sheet open. A share or comment sheet,
        /// or a profile or sound opened from Reels, gets the normal layout so
        /// its close and back buttons are reachable.
        private func layoutReels() {
            guard let reels = tabs["reels"], let container = container else { return }
            let path = reels.url?.path ?? "/reels/"
            let onReels = path.hasPrefix("/reels") || path.hasPrefix("/reel/")
            if page.reelsFullScreen != onReels { page.reelsFullScreen = onReels }
            reels.allowsBackForwardNavigationGestures = !onReels
            let top = (onReels && !reelsSheetOpen) ? reelsTop : 0
            let target = CGRect(x: 0, y: -top, width: container.bounds.width, height: container.bounds.height + top)
            guard reels.frame != target else { return }
            guard reels.transform == .identity else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.layoutReels() }
                return
            }
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                reels.frame = target
            }
        }

        @objc private func inboxChanged() {
            pushInbox()
        }

        /// Opens a pinned chat that isn't in the loaded part of the list.
        private func openPinned(_ title: String) {
            guard let dm = tabs["dm"] else { return }
            let path: String
            if let id = InboxStore.shared.threadIDs[title] {
                path = "/direct/t/\(id)/"
            } else {
                let name = title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? title
                path = "/direct/inbox/?lumen_open=\(name)"
            }
            if let url = URL(string: Self.base + path) { dm.load(URLRequest(url: url)) }
        }

        @objc private func memoryWarning() {
            for (id, webView) in tabs where id != activeID && id != "home" {
                webView.removeFromSuperview()
                tabs[id] = nil
                refreshes[id] = nil
                loaded.remove(id)
            }
        }

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            (sender.superview?.superview as? WKWebView)?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { sender.endRefreshing() }
        }

        // MARK: Scripts, settings and blocking

        private func configJSON(_ s: LumenSettings) -> String {
            let cfg: [String: Any] = [
                "focus": s.focus,
                "cards": s.cardFeed,
                "accent": s.accent.css,
                "accent2": s.accent.lightCSS,
                "block": s.blockTracking,
                "theme": s.theme.rawValue
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: cfg),
                  let json = String(data: data, encoding: .utf8) else { return "{}" }
            return json
        }

        func installScripts(_ s: LumenSettings) {
            let controller = config.userContentController
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(source: "window.__lumenConfig = \(configJSON(s));",
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true))
            if s.theme.isOverride, let fonts = Self.fontScript {
                controller.addUserScript(WKUserScript(source: fonts, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            for source in scriptSources {
                controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }

        func sync(_ s: LumenSettings) {
            let now = Snapshot(s)
            guard let old = applied, now != old else { return }
            applied = now
            installScripts(s)
            refreshes.values.forEach { $0.tintColor = s.accent.uiColor }
            let js = "window.__lumenApply && window.__lumenApply(\(configJSON(s)))"
            tabs.values.forEach { $0.evaluateJavaScript(js) }
            if now.block != old.block {
                applyBlocking(now.block) { [weak self] in
                    self?.tabs.values.forEach { $0.reload() }
                }
            }
            if now.focus && activeID == "reels" {
                select("home", path: "/")
            }
        }

        func applyBlocking(_ on: Bool, then done: @escaping () -> Void) {
            let controller = config.userContentController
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

        // MARK: Navigation

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let id = tabID(of: webView) else { return }
            refreshes[id]?.endRefreshing()
            loaded.insert(id)
            if id == activeID {
                page.tabLoading = false
                if page.offline { page.offline = false }
            } else {
                webView.evaluateJavaScript("window.__lumenSetActive && window.__lumenSetActive(false)")
            }
            if id == "dm" { pushInbox() }
            if id == "reels" {
                // Reel controls sit just below the status bar.
                webView.evaluateJavaScript("document.documentElement.style.setProperty('--lumen-top', '\(Int(reelsTop))px')")
            }
            guard !didReportLoaded else { return }
            didReportLoaded = true
            page.pageLoaded = true
            // Warm up Messages and Reels so the first switch to them is instant.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self = self, self.page.loggedIn, self.tabs["dm"] == nil else { return }
                _ = self.makeTab("dm", url: URL(string: Self.base + "/direct/inbox/")!)
            }
            // And Explore and your profile, so every tab opens instantly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
                guard let self = self, self.page.loggedIn, self.tabs["explore"] == nil, !LumenSettings.shared.focus else { return }
                _ = self.makeTab("explore", url: URL(string: Self.base + "/explore/")!)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in
                guard let self = self, self.page.loggedIn, self.tabs["me"] == nil, let user = self.page.username else { return }
                _ = self.makeTab("me", url: URL(string: Self.base + "/(user)/")!)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if let id = tabID(of: webView) { refreshes[id]?.endRefreshing() }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard let id = tabID(of: webView) else { return }
            refreshes[id]?.endRefreshing()
            let ns = error as NSError
            let offlineCodes = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                                NSURLErrorDataNotAllowed, NSURLErrorCannotFindHost, NSURLErrorTimedOut]
            if id == activeID, ns.domain == NSURLErrorDomain, offlineCodes.contains(ns.code) {
                page.offline = true
                page.pageLoaded = true
                page.tabLoading = false
            }
        }

        private func isInside(_ host: String) -> Bool {
            Self.insideHosts.contains { host == $0 || host.hasSuffix("." + $0) }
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
            let sender = message.webView
            switch type {
            case "tap":
                if let sender = sender, sender === tabs[activeID] { tapFeedback.impactOccurred(intensity: 0.6) }
            case "chrome":
                updateChrome(body, from: sender)
            case "inbox":
                guard let sender = sender, sender === tabs["dm"],
                      let raw = body["items"] as? [[String: Any]] else { return }
                page.inbox = raw.compactMap { d in
                    guard let title = d["title"] as? String, !title.isEmpty else { return nil }
                    return InboxThread(title: title,
                                       preview: d["preview"] as? String ?? "",
                                       avatar: (d["avatar"] as? String).flatMap { URL(string: $0) },
                                       unread: d["unread"] as? Bool ?? false)
                }
            case "scroll":
                guard let sender = sender, sender === tabs[activeID] else { return }
                let down = body["down"] as? Bool ?? false
                if page.barHidden != down { page.barHidden = down }
            case "sheet":
                guard let sender = sender, sender === tabs["reels"] else { return }
                reelsSheetOpen = body["open"] as? Bool ?? false
                layoutReels()
            case "inboxHello":
                pushInbox()
            case "inboxCategory":
                page.categoryPrompt = body["title"] as? String ?? ""
            case "categoryMenu":
                page.categoryMenu = body["name"] as? String
            case "inboxHideAll":
                InboxStore.shared.hideAll = body["on"] as? Bool ?? false
            case "openPinned":
                if let title = body["title"] as? String { openPinned(title) }
            case "rowMenu":
                guard let title = body["title"] as? String else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                page.rowMenu = InboxThread(title: title, preview: "",
                                           avatar: (body["avatar"] as? String).flatMap { URL(string: $0) },
                                           unread: body["unread"] as? Bool ?? false)
            case "thread":
                guard let id = body["id"] as? String, let title = body["title"] as? String else { return }
                InboxStore.shared.threadIDs[title] = id
            case "reels":
                guard let sender = sender, sender === tabs["reels"],
                      let raw = body["items"] as? [[String: Any]] else { return }
                page.addReels(raw.compactMap { Self.reel(from: $0) })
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

        private static func reel(from d: [String: Any]) -> ReelItem? {
            guard let code = d["code"] as? String,
                  let link = d["video"] as? String,
                  let video = URL(string: link) else { return nil }
            return ReelItem(code: code,
                            mediaID: d["id"] as? String ?? "",
                            video: video,
                            poster: (d["poster"] as? String).flatMap { URL(string: $0) },
                            user: d["user"] as? String ?? "",
                            avatar: (d["avatar"] as? String).flatMap { URL(string: $0) },
                            verified: d["verified"] as? Bool ?? false,
                            following: d["following"] as? Bool,
                            caption: d["caption"] as? String ?? "",
                            audio: d["audio"] as? String ?? "",
                            likes: (d["likes"] as? NSNumber)?.intValue ?? 0,
                            comments: (d["comments"] as? NSNumber)?.intValue ?? 0,
                            liked: d["liked"] as? Bool ?? false,
                            saved: d["saved"] as? Bool ?? false)
        }

        private func updateChrome(_ body: [String: Any], from sender: WKWebView?) {
            guard let sender = sender else { return }
            if (body["loggedIn"] as? Bool) == true, !page.loggedIn { page.loggedIn = true }
            if let user = body["username"] as? String, !user.isEmpty, page.username != user {
                page.username = user
                UserDefaults.standard.set(user, forKey: "lumen.username")
            }
            if let link = body["avatar"] as? String, let url = URL(string: link), page.avatarURL != url {
                page.avatarURL = url
            }
            if (body["dmFound"] as? Bool) == true {
                let dm = (body["dm"] as? NSNumber)?.intValue ?? 0
                if page.dmBadge != dm {
                    page.dmBadge = dm
                    NotificationPoller.shared.noteUnread(dm, viewingMessages: activeID == "dm")
                }
            }
            // Path and sign-in state only from the tab on screen.
            guard sender === tabs[activeID] else { return }
            if let logged = body["loggedIn"] as? Bool, page.loggedIn != logged { page.loggedIn = logged }
            if let path = body["path"] as? String, page.path != path { page.path = path }
        }

        // MARK: Reel actions (like, save, follow) through Instagram's own buttons

        private func queueAct(_ code: String, _ kind: String, _ want: Bool) {
            actQueue.append((code: code, kind: kind, want: want))
            runNextAct()
        }

        private func runNextAct() {
            guard !actBusy, !actQueue.isEmpty else { return }
            actBusy = true
            let job = actQueue.removeFirst()
            // The quiet flag keeps this invisible page from playing sound.
            actionWebView.load(URLRequest(url: URL(string: Self.base + "/reel/\(job.code)/?lumen_feeder=1")!))
            tryAct(job, attempt: 0)
        }

        private func tryAct(_ job: (code: String, kind: String, want: Bool), attempt: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self = self else { return }
                let js = "window.__lumenAct ? window.__lumenAct('\(job.kind)', \(job.want)) : 'missing'"
                self.actionWebView.evaluateJavaScript(js) { result, _ in
                    let state = result as? String ?? "missing"
                    if state == "missing" && attempt < 16 {
                        self.tryAct(job, attempt: attempt + 1)
                        return
                    }
                    if state == "missing" {
                        self.page.revertAct(job.code, kind: job.kind)
                        self.page.showNotice("Couldn\u{2019}t reach Instagram")
                    }
                    self.actBusy = false
                    self.runNextAct()
                }
            }
        }

        // MARK: Share and save

        private func presentShare(_ url: URL) {
            guard var top = container?.window?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = container
            top.present(sheet, animated: true)
        }

        private func finish(_ ok: Bool, _ message: String) {
            DispatchQueue.main.async {
                self.noticeFeedback.notificationOccurred(ok ? .success : .error)
                self.page.toast(message)
            }
        }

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

/// The reels page fills the screen: it reports no safe area to Instagram's
/// page, so the video runs up behind the status bar.
final class FullBleedWebView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}
