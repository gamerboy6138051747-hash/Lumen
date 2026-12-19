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

/// Shared state between the web page and the native UI around it.
final class PageModel: ObservableObject {
    @Published var pageLoaded = false
    @Published var showNativeBar = false
    @Published var path = "/"
    @Published var username: String?
    @Published var avatarURL: URL?
    @Published var dmBadge = 0
    @Published var offline = false
    @Published var showSettings = false
    @Published var zoom: IdentifiedURL?

    weak var webView: WKWebView?
    var pendingURL: URL?
    var didStartLoad = false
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

    func run(_ js: String) {
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func go(_ path: String) {
        run("window.__lumenGo && window.__lumenGo(\(Self.jsString(path)))")
    }

    func toast(_ text: String) {
        run("window.__lumenToast && window.__lumenToast(\(Self.jsString(text)))")
    }

    func open(_ url: URL) {
        if didStartLoad, let webView = webView {
            webView.load(URLRequest(url: url))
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

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            // The page sits inside the safe area, so nothing hides under the
            // notch or home indicator. The web view moves up with the keyboard,
            // which keeps the DM composer pinned above it.
            InstagramWebView(page: page, settings: settings)

            if page.showNativeBar && page.pageLoaded && !page.offline {
                NativeTabBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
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
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.showNativeBar)
        .animation(.easeInOut(duration: 0.45), value: page.pageLoaded)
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
