import SwiftUI
import UIKit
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
    /// Your profile picture, fetched with the same identity as the pages.
    @Published var avatarImage: UIImage?
    @Published var dmBadge = 0
    @Published var offline = false
    @Published var showSettings = false
    @Published var zoom: IdentifiedURL?
    @Published var notice: String?
    /// The menu bar slides away while you scroll down a page.
    @Published var barHidden = false
    /// True while the Reels tab is showing reels (full screen, no menu bar).
    /// A profile or sound opened from Reels gets the menu bar back.
    @Published var reelsFullScreen = true
    /// True while Instagram's story or post editor is open: Lumen's bar and
    /// effects step aside so nothing sits on top of it.
    @Published var creating = false
    /// Lumen's story composer.
    @Published var storyComposer = false

    weak var webView: WKWebView?
    var pendingURL: URL?
    var didStartLoad = false

    // Wired up by the web layer.
    var onSelectTab: ((String, String) -> Void)?
    var onOpen: ((URL) -> Void)?
    /// Saves a picture of the home feed for an instant next launch.
    var onSnapshot: (() -> Void)?
    /// Hands a finished story picture to Instagram's story upload.
    var onStoryReady: ((UIImage) -> Void)?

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
        guard pageLoaded, loggedIn, !offline, !creating else { return false }
        let hidden = ["/direct/t/", "/stories/", "/create/", "/accounts/", "/challenge/", "/auth_platform/"]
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
    /// Last picture of your feed, shown the moment Lumen opens.
    @State private var launchImage = LaunchSnapshot.load()

    var body: some View {
        ZStack(alignment: .bottom) {
            settings.theme.background.ignoresSafeArea()

            // One live page per tab. The page sits inside the safe area and
            // moves up with the keyboard, keeping the DM composer above it.
            InstagramWebView(page: page, settings: settings)
                .fullScreenCover(isPresented: $page.storyComposer) {
                    StoryComposer { image in page.onStoryReady?(image) }
                        .environmentObject(settings)
                }

            if page.tabLoading && page.pageLoaded && !page.offline {
                TabLoader()
                    // Never block touches (or the swipe out of Reels) while loading.
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(0.5)
            }

            // Reels take the whole screen; the menu bar steps aside there.
            if page.barVisible && !(page.activeTab == "reels" && page.reelsFullScreen) {
                NativeTabBar()
                    .offset(y: page.barHidden ? 120 : 0)
                    .opacity(page.barHidden ? 0 : 1)
                    .animation(.spring(response: 0.32, dampingFraction: 0.86), value: page.barHidden)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }

            if settings.theme.isOverride && !page.creating && !page.path.hasPrefix("/stories/") {
                Scanlines().zIndex(1.45)
            }
            GlitchFlash(trigger: page.activeTab).zIndex(1.46)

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
                if let image = launchImage {
                    LaunchSnapshotView(image: image)
                        .transition(.opacity)
                        .zIndex(3)
                } else {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(3)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.barVisible)
        .animation(.easeInOut(duration: 0.35), value: page.pageLoaded)
        .animation(.easeOut(duration: 0.15), value: page.tabLoading)
        .animation(.easeOut(duration: 0.15), value: page.activeTab)
        .animation(.easeInOut(duration: 0.3), value: page.offline)
        .sheet(isPresented: $page.showSettings) {
            SettingsSheet()
                .environmentObject(settings)
                .environmentObject(page)
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: $page.zoom) { item in
            ZoomViewer(url: item.url)
        }
        .onOpenURL { url in
            page.handleDeepLink(url)
        }
        .onAppear {
            // Safety net: never leave the user stuck on the launch screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                page.pageLoaded = true
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .inactive:
                // Remember what your feed looks like for an instant next launch.
                page.onSnapshot?()
            case .background:
                NotificationPoller.shared.scheduleNextRefresh()
            default:
                // No extra check on opening: the open app reads your unread
                // count live from the page.
                break
            }
        }
    }
}
