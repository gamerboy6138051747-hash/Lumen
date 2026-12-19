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
    @Published var webSheet: IdentifiedURL?

    // Native inbox and open chat windows
    @Published var inbox: [InboxThread] = []
    @Published var chats: [ChatSession] = []
    @Published var expandedChat: UUID?
    @Published var notice: String?
    /// Long-press menu for a chat in the real inbox.
    @Published var rowMenu: InboxThread?
    /// "" = new category from the inbox; a chat name = new category for that chat.
    @Published var categoryPrompt: String?
    @Published var categoryMenu: String?
    /// The menu bar slides away while you scroll down a page.
    @Published var barHidden = false
    /// True while the Reels tab is showing reels (full screen, no menu bar).
    /// A profile or sound opened from Reels gets the menu bar back.
    @Published var reelsFullScreen = true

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
    var onAct: ((String, String, Bool) -> Void)?
    var onOpenChat: ((String) -> WKWebView)?
    var onInboxMore: (() -> Void)?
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
        onAct?(code, "like", reels[i].liked)
    }

    func toggleSave(_ code: String) {
        guard let i = reels.firstIndex(where: { $0.code == code }) else { return }
        reels[i].saved.toggle()
        onAct?(code, "save", reels[i].saved)
        showNotice(reels[i].saved ? "Saved to your collection" : "Removed from saved")
    }

    func follow(_ code: String) {
        guard let i = reels.firstIndex(where: { $0.code == code }) else { return }
        let user = reels[i].user
        for j in reels.indices where reels[j].user == user { reels[j].following = true }
        onAct?(code, "follow", true)
    }

    /// Undo an optimistic change when Instagram couldn't be reached.
    func revertAct(_ code: String, kind: String) {
        guard let i = reels.firstIndex(where: { $0.code == code }) else { return }
        switch kind {
        case "like":
            reels[i].liked.toggle()
            reels[i].likes = max(0, reels[i].likes + (reels[i].liked ? 1 : -1))
        case "save":
            reels[i].saved.toggle()
        case "follow":
            let user = reels[i].user
            for j in reels.indices where reels[j].user == user { reels[j].following = false }
        default:
            break
        }
    }

    /// Opens one of Instagram's own sheets for a reel: "Comment",
    /// "Share" (send to friends) or "More options".
    func openReelSheet(_ code: String, tap: String) {
        let label = tap.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tap
        if let url = URL(string: "https://www.instagram.com/reel/\(code)/?lumen_quiet=1&lumen_tap=\(label)") {
            webSheet = IdentifiedURL(url: url)
        }
    }

    func shareReel(_ code: String) {
        if let url = URL(string: "https://www.instagram.com/reel/\(code)/") { onShare?(url) }
    }

    func openProfile(_ user: String) {
        guard !user.isEmpty else { return }
        openPath("/\(user)/")
    }

    // MARK: Chats

    func moreInbox() {
        onInboxMore?()
    }

    func openChat(_ thread: InboxThread) {
        if let open = chats.first(where: { $0.title == thread.title }) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expandedChat = open.id }
            return
        }
        let path: String
        if let id = InboxStore.shared.threadIDs[thread.title] {
            path = "/direct/t/\(id)/"
        } else {
            let name = thread.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? thread.title
            path = "/direct/inbox/?lumen_open=\(name)"
        }
        startChat(title: thread.title, avatar: thread.avatar, path: path)
    }

    func openChat(title: String, path: String) {
        if let open = chats.first(where: { $0.title == title }) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expandedChat = open.id }
            return
        }
        startChat(title: title, avatar: nil, path: path)
    }

    private func startChat(title: String, avatar: URL?, path: String) {
        guard let make = onOpenChat else { return }
        let session = ChatSession(title: title, avatar: avatar, webView: make(path))
        chats.append(session)
        if chats.count > 5 { chats.removeFirst() }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expandedChat = session.id }
    }

    func closeChat(_ id: UUID) {
        chats.removeAll { $0.id == id }
        if expandedChat == id { expandedChat = nil }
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
    @State private var newCategoryName = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            settings.theme.background.ignoresSafeArea()
                .confirmationDialog(page.categoryMenu ?? "",
                                    isPresented: Binding(get: { page.categoryMenu != nil },
                                                         set: { if !$0 { page.categoryMenu = nil } }),
                                    titleVisibility: .visible,
                                    presenting: page.categoryMenu) { name in
                    Button("Delete category", role: .destructive) { InboxStore.shared.removeCategory(name) }
                    Button("Cancel", role: .cancel) {}
                }

            // One live page per tab. The page sits inside the safe area and
            // moves up with the keyboard, keeping the DM composer above it.
            InstagramWebView(page: page, settings: settings)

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

            if settings.theme.isOverride {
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
                SplashView()
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.barVisible)
        .animation(.easeInOut(duration: 0.45), value: page.pageLoaded)
        .animation(.easeOut(duration: 0.15), value: page.tabLoading)
        .animation(.easeOut(duration: 0.15), value: page.activeTab)
        .animation(.easeInOut(duration: 0.3), value: page.offline)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.expandedChat)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page.chats.count)
        .confirmationDialog(page.rowMenu?.title ?? "",
                            isPresented: Binding(get: { page.rowMenu != nil },
                                                 set: { if !$0 { page.rowMenu = nil } }),
                            titleVisibility: .visible,
                            presenting: page.rowMenu) { thread in
            let store = InboxStore.shared
            Button(store.pinned.contains(thread.title) ? "Unpin" : "Pin") { store.togglePin(thread.title) }
            Button(store.hidden.contains(thread.title) ? "Unhide" : "Hide") { store.toggleHide(thread.title) }
            ForEach(store.categories, id: \.self) { name in
                Button(store.assignment[thread.title] == name ? "In \(name) \u{2713}" : "Move to \(name)") {
                    store.assign(thread.title, to: store.assignment[thread.title] == name ? nil : name)
                }
            }
            Button("New category\u{2026}") {
                let title = thread.title
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { page.categoryPrompt = title }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New category",
               isPresented: Binding(get: { page.categoryPrompt != nil },
                                    set: { if !$0 { page.categoryPrompt = nil } })) {
            TextField("Name", text: $newCategoryName)
            Button("Add") {
                let title = page.categoryPrompt ?? ""
                let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                InboxStore.shared.addCategory(name)
                if !title.isEmpty && !name.isEmpty { InboxStore.shared.assign(title, to: name) }
                newCategoryName = ""
            }
            Button("Cancel", role: .cancel) { newCategoryName = "" }
        }
        .sheet(isPresented: $page.showSettings) {
            SettingsSheet()
                .environmentObject(settings)
                .environmentObject(page)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $page.webSheet) { item in
            WebSheet(url: item.url)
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
