import SwiftUI
import WebKit
import Photos
import UIKit

/// Keeps one live Instagram page per tab (like the real app keeps each tab
/// alive), so switching tabs is instant and keeps your place.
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
        // Tab swipe
        private var panStart: CGPoint = .zero
        private var panAllowed = false
        /// nil until the drag shows its direction: true = sideways, false = scrolling.
        private var panSideways: Bool?
        /// Whether Instagram's comment or share sheet is open on Reels.
        private var reelsSheetOpen = false
        /// Status bar height above the full-screen reels page.
        private var reelsTop: CGFloat = 0
        // Background warm-up of the other tabs, one at a time.
        private var preloadQueue: [String] = []
        private var preloading: String?
        /// The tab whose story or post button opened Lumen's composer.
        private var composerTarget: String?
        private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
        private let noticeFeedback = UINotificationFeedbackGenerator()

        private lazy var scriptSources: [String] = ["shield", "lumen"].compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }

        private static let base = "https://www.instagram.com"

        /// Override's Rajdhani for Instagram's own text. The page gets the font
        /// as data (nothing is downloaded), so Instagram's page rules allow it.
        private static let fontScript: String? = makeFontScript()

        private static func makeFontScript() -> String? {
            let fonts: [(String, String)] = [("Rajdhani-Medium", "500"), ("Rajdhani-SemiBold", "600"),
                                             ("Rajdhani-Bold", "700")]
            var parts: [String] = []
            for font in fonts {
                guard let url = Bundle.main.url(forResource: font.0, withExtension: "ttf"),
                      let data = try? Data(contentsOf: url) else { continue }
                let encoded: String = data.base64EncodedString()
                parts.append("['" + font.1 + "','" + encoded + "']")
            }
            guard !parts.isEmpty else { return nil }
            let list: String = parts.joined(separator: ",")
            var body = "(function () { try { [" + list + "].forEach(function (f) { "
            body += "var b = atob(f[1]), u = new Uint8Array(b.length); "
            body += "for (var i = 0; i < b.length; i++) u[i] = b.charCodeAt(i); "
            body += "var face = new FontFace('LumenRaj', u.buffer, { weight: f[0] }); "
            body += "document.fonts.add(face); face.load(); }); } catch (e) {} })();"
            return body
        }

        // Hosts that stay inside Lumen; any other link opens in Safari.
        private static let insideHosts = ["instagram.com", "cdninstagram.com", "facebook.com",
                                          "fbcdn.net", "fbsbx.com"]

        /// Chats and reels scroll inside the page, and a pull in Instagram's
        /// story or post editor must never reload it: no pull-to-refresh there.
        private static func pullsToRefresh(_ path: String) -> Bool {
            !["/direct", "/reel", "/create", "/stories"].contains { path.hasPrefix($0) }
        }

        private static func path(for id: String, user: String?) -> String {
            switch id {
            case "explore": return "/explore/"
            case "reels": return "/reels/"
            case "dm": return "/direct/inbox/"
            case "me": return "/\(user ?? "")/"
            default: return "/"
            }
        }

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
            page.onComposerDone = { [weak self] output in self?.deliver(output) }

            NotificationCenter.default.addObserver(self, selector: #selector(memoryWarning),
                                                   name: UIApplication.didReceiveMemoryWarningNotification,
                                                   object: nil)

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

            let refresh = UIRefreshControl()
            refresh.tintColor = LumenSettings.shared.accent.uiColor
            refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
            webView.scrollView.refreshControl = refresh
            refreshes[id] = refresh
            observations.append(webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                guard let self = self else { return }
                let path = view.url?.path ?? ""
                // Chats and reels scroll inside the page: no pull-to-refresh there.
                view.scrollView.refreshControl = Self.pullsToRefresh(path) ? self.refreshes[id] : nil
                if id == "reels" { self.layoutReels() }
            })
            webView.isHidden = true
            container?.addSubview(webView)
            tabs[id] = webView
            webView.load(URLRequest(url: url))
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
            page.creating = false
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
            // snapshot of the old one carries on the way it was going and fades.
            let old = previous != id ? tabs[previous] : nil
            let snap = old?.isHidden == false ? old?.snapshotView(afterScreenUpdates: false) : nil
            for (key, other) in tabs where key != id {
                other.isHidden = true
            }
            webView.isHidden = false
            container?.bringSubviewToFront(webView)
            let order = ["home", "explore", "reels", "dm", "me"]
            let forward = (order.firstIndex(of: id) ?? 0) >= (order.firstIndex(of: previous) ?? 0)
            if let snap = snap, let old = old, let container = container {
                // Start from wherever the old page is (it may be mid-swipe).
                let dragged = old.transform.tx
                snap.bounds = old.bounds
                snap.center = old.center
                snap.transform = old.transform
                old.transform = .identity
                container.insertSubview(snap, belowSubview: webView)
                let shift: CGFloat = forward ? 28 : -28
                let exit: CGFloat = (forward ? -1 : 1) * (abs(dragged) + 24)
                webView.alpha = 0
                webView.transform = CGAffineTransform(translationX: shift, y: 0)
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0.5,
                               options: [.allowUserInteraction, .beginFromCurrentState]) {
                    webView.alpha = 1
                    webView.transform = .identity
                    snap.alpha = 0
                    snap.transform = CGAffineTransform(translationX: exit, y: 0).scaledBy(x: 0.985, y: 0.985)
                } completion: { _ in
                    snap.removeFromSuperview()
                }
            } else {
                old?.transform = .identity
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

        // MARK: Swiping between tabs

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// The page follows your finger sideways; let go past ~60pt (or flick
        /// ~30pt) and the next tab glides in, otherwise it springs back.
        /// Swipes that start at the screen edge (back), on photo carousels,
        /// sideways lists or an open sheet are left to Instagram.
        @objc private func tabPan(_ pan: UIPanGestureRecognizer) {
            guard let web = pan.view as? WKWebView, web === tabs[activeID] else { return }
            let move = pan.translation(in: web)
            let fullReels = activeID == "reels" && page.reelsFullScreen
            switch pan.state {
            case .began:
                panStart = pan.location(in: web)
                panSideways = nil
                panAllowed = false
                if fullReels {
                    // Decided right here, without asking the busy reels page.
                    panAllowed = !reelsSheetOpen
                } else if panStart.x >= 22 && panStart.x <= web.bounds.width - 22 {
                    let js = "window.__lumenCanSwipe ? window.__lumenCanSwipe(\(Int(panStart.x)), \(Int(panStart.y))) : true"
                    web.evaluateJavaScript(js) { [weak self] ok, _ in
                        self?.panAllowed = (ok as? Bool) != false
                    }
                }
            case .changed:
                if panSideways == nil, abs(move.x) + abs(move.y) > 12 {
                    panSideways = abs(move.x) > abs(move.y) * 1.3
                }
                guard panSideways == true, panAllowed, neighbor(toLeft: move.x > 0) != nil else {
                    if web.transform != .identity { settleBack(web) }
                    return
                }
                web.transform = CGAffineTransform(translationX: move.x * 0.45, y: 0)
            case .ended:
                let speed = pan.velocity(in: web)
                let toLeft = move.x > 0
                let far = abs(move.x) > 60 || (abs(move.x) > 30 && abs(speed.x) > 450)
                if panSideways == true, panAllowed, far, swipeTab(toLeft: toLeft) { return }
                settleBack(web)
                if fullReels, reelsSheetOpen, toLeft, far, panStart.x < 44 {
                    // A way out of a share or comment sheet: swipe in from the left edge.
                    web.evaluateJavaScript("window.__lumenCloseSheet && window.__lumenCloseSheet()")
                }
            case .cancelled, .failed:
                settleBack(web)
            default:
                break
            }
        }

        private func settleBack(_ web: WKWebView) {
            guard web.transform != .identity else { return }
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.4,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                web.transform = .identity
            }
        }

        private func neighbor(toLeft: Bool) -> (id: String, path: String)? {
            var order = ["home"]
            if !LumenSettings.shared.focus { order += ["explore", "reels"] }
            order.append("dm")
            if page.username != nil { order.append("me") }
            guard let i = order.firstIndex(of: activeID) else { return nil }
            let j = toLeft ? i - 1 : i + 1
            guard order.indices.contains(j) else { return nil }
            let id = order[j]
            return (id, Self.path(for: id, user: page.username))
        }

        @discardableResult
        private func swipeTab(toLeft: Bool) -> Bool {
            guard let next = neighbor(toLeft: toLeft) else { return false }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            page.selectTab(next.id, path: next.path)
            return true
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

        // MARK: Warm-up, memory, refresh

        /// Warms up the other tabs one at a time, each once the one before has
        /// finished, so launch never has several pages loading at once.
        private func startPreloading() {
            preloadQueue = ["dm"] + (LumenSettings.shared.focus ? [] : ["explore"]) + ["me"]
            preloadNext(after: 2.0)
        }

        private func preloadNext(after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.page.loggedIn else { return }
                while !self.preloadQueue.isEmpty {
                    let id = self.preloadQueue.removeFirst()
                    if self.tabs[id] != nil { continue }
                    if id == "me" && self.page.username == nil { continue }
                    guard let url = URL(string: Self.base + Self.path(for: id, user: self.page.username)) else { continue }
                    self.preloading = id
                    _ = self.makeTab(id, url: url)
                    return
                }
            }
        }

        private func preloadDone(_ id: String) {
            guard id == preloading else { return }
            preloading = nil
            preloadNext(after: 1.2)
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

        /// A picture of the home feed, shown instantly next time Lumen opens
        /// while the live page loads.
        func saveLaunchSnapshot() {
            guard activeID == "home", let home = tabs["home"], loaded.contains("home"), page.loggedIn else { return }
            let shot = WKSnapshotConfiguration()
            shot.afterScreenUpdates = false
            home.takeSnapshot(with: shot) { image, _ in
                guard let image = image else { return }
                DispatchQueue.global(qos: .utility).async { LaunchSnapshot.save(image) }
            }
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
            if id == "reels" {
                // Reel controls sit just below the status bar.
                webView.evaluateJavaScript("document.documentElement.style.setProperty('--lumen-top', '\(Int(reelsTop))px')")
            }
            ensureUserAgent(webView) {}
            preloadDone(id)
            guard !didReportLoaded else { return }
            didReportLoaded = true
            page.pageLoaded = true
            startPreloading()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard let id = tabID(of: webView) else { return }
            refreshes[id]?.endRefreshing()
            preloadDone(id)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard let id = tabID(of: webView) else { return }
            refreshes[id]?.endRefreshing()
            preloadDone(id)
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
            // Only Instagram's own page (not anything embedded in it) can talk to Lumen.
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.host.hasSuffix("instagram.com"),
                  let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            let sender = message.webView
            switch type {
            case "tap":
                if let sender = sender, sender === tabs[activeID] { tapFeedback.impactOccurred(intensity: 0.6) }
            case "chrome":
                updateChrome(body, from: sender)
            case "scroll":
                guard let sender = sender, sender === tabs[activeID] else { return }
                let down = body["down"] as? Bool ?? false
                if page.barHidden != down { page.barHidden = down }
            case "creating":
                // Instagram's story or post editor opened or closed in this tab.
                guard let sender = sender, sender === tabs[activeID] else { return }
                let on = body["on"] as? Bool ?? false
                if page.creating != on { page.creating = on }
                let path = sender.url?.path ?? ""
                sender.scrollView.refreshControl = (on || !Self.pullsToRefresh(path)) ? nil : refreshes[activeID]
            case "storyPick":
                // Instagram's story button was tapped: open Lumen's composer.
                guard let sender = sender, let id = tabID(of: sender) else { return }
                composerTarget = id
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                page.composer = ComposerRequest(mode: .story)
            case "postPick":
                // Instagram's new-post button was tapped: the composer makes the post.
                guard let sender = sender, let id = tabID(of: sender) else { return }
                composerTarget = id
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                page.composer = ComposerRequest(mode: .post)
            case "toStory":
                // A post or reel you found, onto your story.
                guard let sender = sender, sender === tabs[activeID] else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                makeCard(body, from: sender)
            case "uploaded":
                // Instagram finished posting; clear any upload screen it left behind.
                guard let sender = sender else { return }
                let kind = body["kind"] as? String ?? "story"
                noticeFeedback.notificationOccurred(.success)
                page.showNotice(kind == "post" ? "Posted" : "Added to your story")
                if (body["stuck"] as? Bool) == true {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.reload() }
                }
            case "sheet":
                guard let sender = sender, sender === tabs["reels"] else { return }
                reelsSheetOpen = body["open"] as? Bool ?? false
                layoutReels()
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
                save(url, isVideo: (body["kind"] as? String) == "video", via: sender)
            default:
                break
            }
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
                loadAvatar(url, via: sender)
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

        // MARK: Downloads with the pages' own identity

        /// Downloads (your profile picture, saved reels) carry the same
        /// identity as the pages, Safari on this iPhone, instead of an app's.
        private func ensureUserAgent(_ web: WKWebView?, then: @escaping () -> Void) {
            guard LumenNet.userAgent == nil, let web = web else { then(); return }
            web.evaluateJavaScript("navigator.userAgent") { ua, _ in
                if let ua = ua as? String, !ua.isEmpty { LumenNet.userAgent = ua }
                then()
            }
        }

        private func loadAvatar(_ url: URL, via web: WKWebView) {
            ensureUserAgent(web) { [weak self] in
                LumenNet.fetch(url) { data in
                    guard let data = data, let image = UIImage(data: data) else { return }
                    DispatchQueue.main.async {
                        guard let self = self, self.page.avatarURL == url else { return }
                        self.page.avatarImage = image
                    }
                }
            }
        }

        // MARK: Stories and posts

        /// The composer's finished pictures go into Instagram's own story or
        /// post upload, in the tab that asked for them (Home otherwise).
        private func deliver(_ output: ComposerOutput) {
            let target = composerTarget ?? "home"
            composerTarget = nil
            let files = output.images.compactMap { $0.jpegData(compressionQuality: 0.9)?.base64EncodedString() }
            guard !files.isEmpty else { return }
            if activeID != target {
                page.selectTab(target, path: Self.path(for: target, user: page.username))
            }
            let js: String
            if output.mode == .story {
                js = "window.__lumenStoryFile ? window.__lumenStoryFile('" + files[0] + "') : 'missing'"
            } else {
                let list = "['" + files.joined(separator: "','") + "']"
                js = "window.__lumenPostFiles ? window.__lumenPostFiles(" + list + ") : 'missing'"
            }
            let story = output.mode == .story
            let send: () -> Void = { [weak self] in
                guard let self = self, let web = self.tabs[target] else { return }
                web.evaluateJavaScript(js) { result, _ in
                    let state = result as? String ?? "missing"
                    if state == "waiting" || state == "missing" {
                        self.page.showNotice(story ? "Tap Instagram\u{2019}s story button: your picture goes straight in"
                                                   : "Tap Instagram\u{2019}s new post button: your pictures go straight in")
                    }
                }
            }
            let wait = loaded.contains(target) ? 0.4 : 3.0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { send() }
        }

        /// Builds a story card from a post or reel: its picture, the poster's
        /// name and photo, and the first line of the caption.
        private func makeCard(_ body: [String: Any], from web: WKWebView) {
            let handle = body["handle"] as? String ?? ""
            let caption = (body["caption"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isReel = (body["isVideo"] as? Bool) == true || ((body["url"] as? String) ?? "").contains("/reel")
            let imageURL = (body["image"] as? String).flatMap { URL(string: $0) }
                ?? (body["poster"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            let avatarURL = (body["avatar"] as? String).flatMap { URL(string: $0) }
            let pageURL = (body["url"] as? String).flatMap { URL(string: $0) }
            var rect: CGRect?
            if let r = body["rect"] as? [String: Any], let x = r["x"] as? Double, let y = r["y"] as? Double,
               let w = r["w"] as? Double, let h = r["h"] as? Double, w > 20, h > 20 {
                rect = CGRect(x: x, y: y, width: w, height: h)
            }
            page.toast("Making your story\u{2026}")
            ensureUserAgent(web) {
                Task { @MainActor in
                    var image: UIImage?
                    if let url = imageURL, let data = await LumenNet.data(url) { image = UIImage(data: data) }
                    if image == nil, let rect = rect { image = await self.snapshot(web, rect: rect) }
                    if image == nil, let link = pageURL { image = await Self.previewImage(link) }
                    guard let picture = image else {
                        self.page.showNotice("Couldn\u{2019}t get that picture")
                        return
                    }
                    var avatar: UIImage?
                    if let url = avatarURL, let data = await LumenNet.data(url) { avatar = UIImage(data: data) }
                    let card = PostCard(image: picture, avatar: avatar, handle: handle, caption: caption, isReel: isReel)
                    self.composerTarget = "home"
                    self.page.composer = ComposerRequest(mode: .story, card: card)
                }
            }
        }

        /// What's on screen inside the rect (a reel's current frame). Nil if blank.
        @MainActor
        private func snapshot(_ web: WKWebView, rect: CGRect) async -> UIImage? {
            let config = WKSnapshotConfiguration()
            config.rect = rect
            config.afterScreenUpdates = true
            let image: UIImage? = await withCheckedContinuation { done in
                web.takeSnapshot(with: config) { image, _ in done.resume(returning: image) }
            }
            guard let shot = image, !Self.isBlank(shot) else { return nil }
            return shot
        }

        private static func isBlank(_ image: UIImage) -> Bool {
            guard let cg = image.cgImage else { return true }
            var pixel = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]) < 12
        }

        /// A public post's preview picture (its og:image), fetched without your account.
        private static func previewImage(_ link: URL) async -> UIImage? {
            guard let data = await LumenNet.data(link), let html = String(data: data, encoding: .utf8),
                  let range = html.range(of: "property=\"og:image\" content=\"") else { return nil }
            let rest = html[range.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let raw = String(rest[..<end]).replacingOccurrences(of: "&amp;", with: "&")
            guard let url = URL(string: raw), let image = await LumenNet.data(url) else { return nil }
            return UIImage(data: image)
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

        private func save(_ url: URL, isVideo: Bool, via web: WKWebView?) {
            page.toast("Saving\u{2026}")
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    self.finish(false, "Allow Photos access for Lumen in Settings")
                    return
                }
                DispatchQueue.main.async {
                    self.ensureUserAgent(web) {
                        LumenNet.download(url) { tmp in
                            guard let tmp = tmp else {
                                self.finish(false, "Download failed")
                                return
                            }
                            self.store(tmp, isVideo: isVideo)
                        }
                    }
                }
            }
        }

        /// Runs inside the download's completion, while the file still exists.
        private func store(_ tmp: URL, isVideo: Bool) {
            if isVideo {
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("mp4")
                do {
                    try FileManager.default.moveItem(at: tmp, to: file)
                } catch {
                    finish(false, "Download failed")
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
                    finish(false, "Could not read image")
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
                }) { ok, _ in
                    self.finish(ok, ok ? "Saved to Photos" : "Could not save")
                }
            }
        }
    }
}

/// The reels page fills the screen: it reports no safe area to Instagram's
/// page, so the video runs up behind the status bar.
final class FullBleedWebView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}
