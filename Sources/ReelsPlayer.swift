import SwiftUI
import UIKit
import AVFoundation
import Combine
import WebKit

// MARK: - Model

struct ReelItem: Identifiable, Equatable {
    let code: String
    let mediaID: String
    let video: URL
    let poster: URL?
    let user: String
    let avatar: URL?
    let verified: Bool
    var following: Bool?
    let caption: String
    let audio: String
    var likes: Int
    let comments: Int
    var liked: Bool
    var saved: Bool

    var id: String { code }
}

// MARK: - Screen

/// Lumen's own reels player: native vertical paging, the next reel
/// buffering ahead, and a themed overlay.
struct ReelsScreen: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        ZStack {
            settings.theme.background.ignoresSafeArea()
            if let web = page.webReelsView {
                // Fallback when Instagram stopped feeding the native player:
                // Instagram's own reels, right where you were.
                ChatWebViewHost(webView: web)
                    .padding(.bottom, 74)
            } else if page.reels.isEmpty {
                TabLoader()
            } else {
                ReelsPager()
                    .ignoresSafeArea()
            }
        }
    }
}

struct ReelsPager: UIViewControllerRepresentable {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    func makeUIViewController(context: Context) -> ReelsPagerController {
        ReelsPagerController(model: page, settings: settings)
    }

    func updateUIViewController(_ controller: ReelsPagerController, context: Context) {
        controller.itemsChanged()
    }
}

final class ReelsPagerController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private let model: PageModel
    private let settings: LumenSettings
    private var subscriptions = Set<AnyCancellable>()

    init(model: PageModel, settings: LumenSettings) {
        self.model = model
        self.settings = settings
        super.init(transitionStyle: .scroll, navigationOrientation: .vertical,
                   options: [.interPageSpacing: 0])
        dataSource = self
        delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var current: ReelPageController? {
        viewControllers?.first as? ReelPageController
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        model.$reelsMuted
            .sink { [weak self] muted in self?.current?.setMuted(muted) }
            .store(in: &subscriptions)
        model.$webSheet
            .sink { [weak self] sheet in
                // Pause while a comments/share/menu sheet is open.
                if sheet != nil { self?.current?.pause() } else if self?.view.window != nil { self?.current?.play() }
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.current?.pause() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                guard let self = self, self.view.window != nil, self.model.webSheet == nil else { return }
                self.current?.play()
            }
            .store(in: &subscriptions)

        itemsChanged()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        current?.play()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewControllers?.forEach { ($0 as? ReelPageController)?.pause() }
    }

    func itemsChanged() {
        guard (viewControllers?.isEmpty ?? true), !model.reels.isEmpty else { return }
        let start = min(max(model.reelIndex, 0), model.reels.count - 1)
        setViewControllers([makePage(start)], direction: .forward, animated: false)
        if view.window != nil { current?.play() }
    }

    private func makePage(_ index: Int) -> ReelPageController {
        ReelPageController(index: index, item: model.reels[index], model: model, settings: settings)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? ReelPageController, page.index > 0,
              page.index - 1 < model.reels.count else { return nil }
        return makePage(page.index - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let page = viewController as? ReelPageController else { return nil }
        if page.index + 5 >= model.reels.count { model.moreReels() }
        guard page.index + 1 < model.reels.count else { return nil }
        return makePage(page.index + 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        pendingViewControllers.forEach { ($0 as? ReelPageController)?.prepare() }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController],
                            transitionCompleted completed: Bool) {
        guard completed, let now = current else { return }
        previousViewControllers.forEach { ($0 as? ReelPageController)?.pause() }
        now.play()
        model.reelMoved(now.index)
    }
}

final class ReelPageController: UIViewController {
    let index: Int
    let item: ReelItem
    private weak var model: PageModel?
    private let settings: LumenSettings
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerLayer = AVPlayerLayer()
    private let poster = UIImageView()
    private let progress = CALayer()
    private var timeObserver: Any?
    private var isPlaying = false

    init(index: Int, item: ReelItem, model: PageModel, settings: LumenSettings) {
        self.index = index
        self.item = item
        self.model = model
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        if let observer = timeObserver { player.removeTimeObserver(observer) }
        player.pause()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        poster.contentMode = .scaleAspectFill
        poster.clipsToBounds = true
        poster.frame = view.bounds
        poster.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(poster)
        if let url = item.poster {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data = data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async { self?.poster.image = image }
            }.resume()
        }

        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(playerLayer)
        let template = AVPlayerItem(url: item.video)
        template.preferredForwardBufferDuration = 5
        looper = AVPlayerLooper(player: player, templateItem: template)
        player.isMuted = model?.reelsMuted ?? false

        progress.backgroundColor = settings.accent.uiColor.cgColor
        view.layer.addSublayer(progress)

        if let model = model {
            let overlay = ReelOverlay(code: item.code,
                                      onTogglePlay: { [weak self] in self?.togglePlay() ?? false },
                                      onSave: { [weak self] in self?.save() })
                .environmentObject(model)
                .environmentObject(settings)
            let host = UIHostingController(rootView: AnyView(overlay))
            host.view.backgroundColor = .clear
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20),
                                                      queue: .main) { [weak self] time in
            self?.updateProgress(time)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playerLayer.frame = view.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.frame = CGRect(x: 0, y: view.bounds.height - view.safeAreaInsets.bottom - 70,
                                width: progress.frame.width, height: 2)
        CATransaction.commit()
    }

    private func updateProgress(_ time: CMTime) {
        guard let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
        let fraction = CGFloat(time.seconds.truncatingRemainder(dividingBy: duration) / duration)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.frame.size.width = view.bounds.width * fraction
        CATransaction.commit()
    }

    /// Loads the page (and starts buffering) before it scrolls in.
    func prepare() {
        loadViewIfNeeded()
    }

    func play() {
        player.isMuted = model?.reelsMuted ?? false
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func setMuted(_ muted: Bool) {
        player.isMuted = muted
    }

    private func togglePlay() -> Bool {
        if isPlaying { pause() } else { play() }
        return isPlaying
    }

    private func save() {
        model?.saveVideo(item.video)
    }
}

// MARK: - Overlay

struct ReelOverlay: View {
    let code: String
    let onTogglePlay: () -> Bool
    let onSave: () -> Void

    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @State private var paused = false
    @State private var burst = false
    @State private var expanded = false

    private var item: ReelItem? { page.reels.first { $0.code == code } }
    private var theme: LumenTheme { settings.theme }

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { like(fromDoubleTap: true) }
                .onTapGesture {
                    let playing = onTogglePlay()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { paused = !playing }
                }
                .onLongPressGesture(minimumDuration: 0.5) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onSave()
                }

            LinearGradient(colors: [Color.clear, Color.black.opacity(0.65)],
                           startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if paused {
                Image(systemName: "play.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.4), radius: 12)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if burst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(settings.accent.color)
                    .shadow(color: settings.accent.color.opacity(0.8), radius: 24)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if let item = item {
                VStack(spacing: 0) {
                    header
                    Spacer()
                    HStack(alignment: .bottom, spacing: 12) {
                        if theme.isOverride { profiler(item) } else { info(item) }
                        Spacer(minLength: 8)
                        actions(item)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 84)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            if theme.isOverride {
                VStack(alignment: .leading, spacing: 0) {
                    Text("FEED // LIVE")
                        .font(.custom("AvenirNextCondensed-DemiBold", size: 10))
                        .tracking(2)
                        .foregroundStyle(settings.accent.color)
                    Text("REELS")
                        .font(theme.display(22))
                        .tracking(3)
                        .foregroundStyle(Color.white)
                }
            } else {
                Text("Reels")
                    .font(theme.display(20))
                    .foregroundStyle(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: 6)
            }
            Spacer()
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                page.reelsMuted.toggle()
            } label: {
                Image(systemName: page.reelsMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 40, height: 40)
                    .themedPanel(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private func followButton(_ item: ReelItem) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            page.follow(item.code)
        } label: {
            Text(theme.label("Follow"))
                .font(theme.body(13, .semibold))
                .tracking(theme.isOverride ? 1.5 : 0)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .overlay((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule()))
                    .stroke(theme.isOverride ? settings.accent.color : Color.white.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func avatar(_ item: ReelItem, size: CGFloat) -> some View {
        AsyncImage(url: item.avatar) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.white.opacity(0.15)
        }
        .frame(width: size, height: size)
        .clipShape(theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
        .overlay((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
            .stroke(Color.white.opacity(0.6), lineWidth: 1))
        .onTapGesture { page.openProfile(item.user) }
    }

    private func info(_ item: ReelItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                avatar(item, size: 34)
                HStack(spacing: 4) {
                    Text(item.user)
                        .font(theme.body(15, .semibold))
                        .foregroundStyle(Color.white)
                    if item.verified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(settings.accent.lightColor)
                    }
                }
                .onTapGesture { page.openProfile(item.user) }
                if item.following == false { followButton(item) }
            }
            if !item.caption.isEmpty {
                Text(item.caption)
                    .font(theme.body(14))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(expanded ? 8 : 2)
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
            }
            if !item.audio.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 12, weight: .semibold))
                    Text(item.audio)
                        .font(theme.body(13))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 6)
    }

    /// Override: the creator shown as a profiler readout.
    private func profiler(_ item: ReelItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PROFILE")
                .font(.custom("AvenirNextCondensed-DemiBold", size: 10))
                .tracking(2)
                .foregroundStyle(settings.accent.color)
            HStack(spacing: 8) {
                avatar(item, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.user.uppercased())
                        .font(theme.display(18))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .onTapGesture { page.openProfile(item.user) }
                    if item.verified {
                        Text("VERIFIED")
                            .font(.custom("AvenirNextCondensed-DemiBold", size: 9))
                            .tracking(1.5)
                            .foregroundStyle(settings.accent.lightColor)
                    }
                }
                if item.following == false { followButton(item) }
            }
            Text("LIKES \(ReelOverlay.compact(item.likes))  //  COMMENTS \(ReelOverlay.compact(item.comments))")
                .font(.custom("AvenirNextCondensed-Medium", size: 11))
                .tracking(1.2)
                .foregroundStyle(Color.white.opacity(0.65))
            if !item.caption.isEmpty {
                Text(item.caption)
                    .font(theme.body(13))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(expanded ? 8 : 2)
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
            }
            if !item.audio.isEmpty {
                HStack(spacing: 6) {
                    Text("AUDIO")
                        .font(.custom("AvenirNextCondensed-DemiBold", size: 10))
                        .tracking(1.5)
                        .foregroundStyle(settings.accent.color)
                    Text(item.audio.uppercased())
                        .font(.custom("AvenirNextCondensed-Medium", size: 11))
                        .tracking(1)
                        .foregroundStyle(Color.white.opacity(0.8))
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: 270, alignment: .leading)
        .themedPanel(Rectangle())
    }

    private func actions(_ item: ReelItem) -> some View {
        VStack(spacing: 12) {
            ReelActionButton(icon: item.liked ? "heart.fill" : "heart",
                             tint: item.liked ? settings.accent.color : Color.white,
                             label: ReelOverlay.compact(item.likes),
                             tap: { like(fromDoubleTap: false) })
            ReelActionButton(icon: "bubble.right", tint: Color.white,
                             label: ReelOverlay.compact(item.comments),
                             tap: { page.openReelSheet(item.code, tap: "Comment") })
            ReelActionButton(icon: "paperplane", tint: Color.white, label: nil,
                             tap: { page.openReelSheet(item.code, tap: "Share") },
                             hold: { page.shareReel(item.code) })
            ReelActionButton(icon: item.saved ? "bookmark.fill" : "bookmark",
                             tint: item.saved ? settings.accent.color : Color.white, label: nil,
                             tap: { page.toggleSave(item.code) })
            ReelActionButton(icon: "arrow.down.to.line", tint: Color.white, label: nil,
                             tap: { onSave() })
            ReelActionButton(icon: "ellipsis", tint: Color.white, label: nil,
                             tap: { page.openReelSheet(item.code, tap: "More options") })
        }
    }

    private func like(fromDoubleTap: Bool) {
        guard let item = item else { return }
        let willLike = !item.liked
        if fromDoubleTap || willLike {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { burst = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                withAnimation(.easeOut(duration: 0.25)) { burst = false }
            }
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        // A double tap only ever likes, like the real app.
        if fromDoubleTap && item.liked { return }
        page.toggleLike(item.code)
    }

    static func compact(_ n: Int) -> String {
        switch n {
        case 1_000_000...:
            return String(format: "%.1fM", Double(n) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
        case 10_000...:
            return "\(n / 1000)K"
        case 1000...:
            return String(format: "%.1fK", Double(n) / 1000).replacingOccurrences(of: ".0K", with: "K")
        default:
            return "\(n)"
        }
    }
}

struct ReelActionButton: View {
    let icon: String
    let tint: Color
    let label: String?
    let tap: () -> Void
    var hold: (() -> Void)? = nil

    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .themedPanel(Circle())
            if let label = label {
                Text(label)
                    .font(settings.theme.body(12, .semibold))
                    .foregroundStyle(Color.white)
                    .shadow(color: .black.opacity(0.4), radius: 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            tap()
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            guard let hold = hold else { return }
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            hold()
        }
    }
}

// MARK: - Instagram sheets (comments, send to friends, the "..." menu)

struct WebSheet: View {
    let url: URL
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        SheetWebView(url: url, make: page.makeSheetWebView)
            .ignoresSafeArea(edges: .bottom)
            .background(settings.theme.background)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
}

struct SheetWebView: UIViewRepresentable {
    let url: URL
    let make: (() -> WKWebView)?

    func makeUIView(context: Context) -> WKWebView {
        let webView = make?() ?? WKWebView()
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
