import SwiftUI
import WebKit
import Network

@main
struct LumenApp: App {
    @StateObject private var page = PageModel()
    @StateObject private var settings = LumenSettings.shared

    init() {
        NotificationPoller.shared.bootstrap()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(page)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
                .onAppear {
                    NotificationPoller.shared.onOpenPath = page.openPath
                }
        }
    }
}

struct IdentifiedURL: Identifiable {
    let id = UUID()
    let url: URL
}

/// Shared state between the web pages and the native UI around them.
final class PageModel: ObservableObject {
    @Published var pageLoaded = false
    @Published var path = "/"
    @Published var activeTab = "home"
    @Published var tabLoading = false
    @Published var loggedIn = UserDefaults.standard.string(forKey: "lumen.username") != nil
    @Published var username: String? = UserDefaults.standard.string(forKey: "lumen.username")
    @Published var avatarURL: URL?
    @Published var dmBadge = 0
    @Published var offline = false
    @Published var showSettings = false
    @Published var zoom: IdentifiedURL?
    @Published var comments: IdentifiedURL?
    @Published var notice: String?

    // Reels player
    @Published var reels: [ReelItem] = []
    @Published var reelIndex = 0
    @Published var reelsMuted = false

    weak var webView: WKWebView?
    var pendingURL: URL?
    var didStartLoad = false

    // Wired up by the web layer.
    var onSelectTab: ((String, String) -> Void)?
    var onOpen: ((URL) -> Void)?
    var onMoreReels: (() -> Void)?
    var onLike: ((String, Bool) -> Void)?
    var onSaveVideo: ((URL) -> Void)?
    var onShare: ((URL) -> Void)?
    var makeSheetWebView: (() -> WKWebView)?

    private let monitor = NWPathMonitor()

    init() {
        // Reconnect by itself when the network comes back.
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async {
                if self?.offline == true { self?.retry() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "lumen.network"))
    }

    /// The native tab bar shows on every signed-in page except full-screen
    /// ones (a DM conversation, stories, account screens).
    var barVisible: Bool {
        guard pageLoaded, loggedIn, !offline else { return false }
        let hidden = ["/direct/t/", "/stories/", "/accounts/", "/challenge/", "/auth_platform/"]
        return !hidden.contains { path.hasPrefix($0) }
    }

    func run(_ js: String) {
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func selectTab(_ id: String, path: String) {
        activeTab = id
        onSelectTab?(id, path)
    }

    func toast(_ text: String) {
        if activeTab == "reels" {
            showNotice(text)
        } else {
            run("window.__lumenToast && window.__lumenToast(\(Self.jsString(text)))")
        }
    }

    func showNotice(_ text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { notice = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self, self.notice == text else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.notice = nil }
        }
    }

    func open(_ url: URL) {
        if didStartLoad, let open = onOpen {
            open(url)
        } else {
            pendingURL = url
        }
    }

    func openPath(_ path: String) {
        if let url = URL(string: "https://www.instagram.com" + path) { open(url) }
    }

    /// lumen://open?u=<instagram link>, or lumen://www.instagram.com/p/...
    func handleDeepLink(_ url: URL) {
        var target: URL?
        if let shared = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "u" })?.value {
            target = URL(string: shared.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let host = url.host {
            var link = "https://" + host + url.path
            if let query = url.query { link += "?" + query }
            target = URL(string: link)
        }
        guard let link = target, let host = link.host?.lowercased(),
              host.hasSuffix("instagram.com") || host.hasSuffix("instagr.am") else { return }
        open(link)
    }

    func retry() {
        offline = false
        guard let webView = webView else { return }
        if webView.url != nil {
            webView.reload()
        } else {
            webView.load(URLRequest(url: URL(string: "https://www.instagram.com/")!))
        }
    }

    // MARK: Reels

    func addReels(_ items: [ReelItem]) {
        let known = Set(reels.map { $0.code })
        let fresh = items.filter { !known.contains($0.code) }
        if !fresh.isEmpty { reels.append(contentsOf: fresh) }
    }

    func moreReels() {
        onMoreReels?()
    }

    func toggleLike(_ code: String) {
        guard let i = reels.firstIndex(where: { $0.code == code }) else { return }
        reels[i].liked.toggle()
        reels[i].likes = max(0, reels[i].likes + (reels[i].liked ? 1 : -1))
        onLike?(code, reels[i].liked)
    }

    func revertLike(_ code: String) {
        guard let i = reels.firstIndex(where: { $0.code == code }) else { return }
        reels[i].liked.toggle()
        reels[i].likes = max(0, reels[i].likes + (reels[i].liked ? 1 : -1))
    }

    func openComments(_ code: String) {
        if let url = URL(string: "https://www.instagram.com/p/\(code)/comments/") {
            comments = IdentifiedURL(url: url)
        }
    }

    func shareReel(_ code: String) {
        if let url = URL(string: "https://www.instagram.com/reel/\(code)/") { onShare?(url) }
    }

    func saveVideo(_ url: URL) {
        onSaveVideo?(url)
    }

    static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }
}

struct ContentView: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            // One live page per tab. The page sits inside the safe area and
            // moves up with the keyboard, keeping the DM composer above it.
            InstagramWebView(page: page, settings: settings)

            if page.tabLoading && page.pageLoaded && !page.offline && page.activeTab != "reels" {
                TabLoader()
                    .transition(.opacity)
                    .zIndex(0.5)
            }

            if page.activeTab == "reels" && page.pageLoaded {
                ReelsScreen()
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .zIndex(0.8)
            }

            if page.barVisible {
                NativeTabBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }

            if let notice = page.notice {
                NoticeView(text: notice)
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1.5)
            }

            if page.offline {
                OfflineView()
                    .transition(.opacity)
                    .zIndex(2)
            }

            if !page.pageLoaded {
                SplashView()
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.barVisible)
        .animation(.easeInOut(duration: 0.45), value: page.pageLoaded)
        .animation(.easeOut(duration: 0.2), value: page.tabLoading)
        .animation(.easeOut(duration: 0.18), value: page.activeTab)
        .animation(.easeInOut(duration: 0.3), value: page.offline)
        .sheet(isPresented: $page.showSettings) {
            SettingsSheet()
                .environmentObject(settings)
                .environmentObject(page)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $page.comments) { item in
            CommentsSheet(url: item.url)
                .environmentObject(page)
                .environmentObject(settings)
        }
        .fullScreenCover(item: $page.zoom) { item in
            ZoomViewer(url: item.url)
        }
        .onOpenURL { url in
            page.handleDeepLink(url)
        }
        .onAppear {
            // Safety net: never leave the user stuck on the splash screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                page.pageLoaded = true
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                NotificationPoller.shared.pollNow()
            case .background:
                NotificationPoller.shared.scheduleNextRefresh()
            default:
                break
            }
        }
    }
}
