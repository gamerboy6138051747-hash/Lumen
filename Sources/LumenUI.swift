import SwiftUI
import UIKit
import UserNotifications

// MARK: - Settings

enum Accent: String, CaseIterable, Identifiable {
    case violet, ice, rose, mint, graphite

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    private var rgb: [Double] {
        switch self {
        case .violet: return [124, 107, 255]
        case .ice: return [86, 176, 255]
        case .rose: return [255, 99, 146]
        case .mint: return [54, 208, 150]
        case .graphite: return [138, 138, 156]
        }
    }

    private var lightRGB: [Double] {
        switch self {
        case .violet: return [167, 155, 255]
        case .ice: return [150, 208, 255]
        case .rose: return [255, 158, 190]
        case .mint: return [128, 232, 190]
        case .graphite: return [205, 205, 216]
        }
    }

    var color: Color { Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255) }
    var lightColor: Color { Color(red: lightRGB[0] / 255, green: lightRGB[1] / 255, blue: lightRGB[2] / 255) }
    var uiColor: UIColor { UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1) }
    var css: String { rgb.map { String(Int($0)) }.joined(separator: ", ") }
    var lightCSS: String { lightRGB.map { String(Int($0)) }.joined(separator: ", ") }
}

final class LumenSettings: ObservableObject {
    static let shared = LumenSettings()
    private let store = UserDefaults.standard

    @Published var accent: Accent { didSet { store.set(accent.rawValue, forKey: "lumen.accent") } }
    @Published var focus: Bool { didSet { store.set(focus, forKey: "lumen.focus") } }
    @Published var cardFeed: Bool { didSet { store.set(cardFeed, forKey: "lumen.cards") } }
    @Published var blockTracking: Bool { didSet { store.set(blockTracking, forKey: "lumen.block") } }
    @Published var dmAlerts: Bool { didSet { store.set(dmAlerts, forKey: "lumen.dmAlerts") } }

    private init() {
        let d = UserDefaults.standard
        accent = Accent(rawValue: d.string(forKey: "lumen.accent") ?? "") ?? .violet
        focus = d.bool(forKey: "lumen.focus")
        cardFeed = d.object(forKey: "lumen.cards") as? Bool ?? true
        blockTracking = d.object(forKey: "lumen.block") as? Bool ?? true
        dmAlerts = d.object(forKey: "lumen.dmAlerts") as? Bool ?? true
    }
}

// MARK: - Glass

extension View {
    /// Liquid Glass on iOS 26, frosted material before that.
    @ViewBuilder
    func lumenGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 0.5))
        }
    }
}

// MARK: - Native tab bar

struct NativeTabBar: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    private struct Tab: Identifiable {
        let id: String
        let icon: String
        let iconOn: String
        let path: String
        let label: String
    }

    private var tabs: [Tab] {
        var list = [Tab(id: "home", icon: "house", iconOn: "house.fill", path: "/", label: "Home")]
        if !settings.focus {
            list.append(Tab(id: "explore", icon: "magnifyingglass", iconOn: "magnifyingglass", path: "/explore/", label: "Explore"))
            list.append(Tab(id: "reels", icon: "play.rectangle", iconOn: "play.rectangle.fill", path: "/reels/", label: "Reels"))
        }
        list.append(Tab(id: "dm", icon: "paperplane", iconOn: "paperplane.fill", path: "/direct/inbox/", label: "Messages"))
        if let user = page.username {
            list.append(Tab(id: "me", icon: "person.crop.circle", iconOn: "person.crop.circle.fill", path: "/\(user)/", label: "Profile"))
        }
        return list
    }

    private func isActive(_ tab: Tab) -> Bool {
        tab.id == page.activeTab
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        page.selectTab(tab.id, path: tab.path)
                    } label: {
                        icon(for: tab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.label)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 58)
            .lumenGlass(in: Capsule())

            RingButton()
                .frame(width: 58, height: 58)
                .lumenGlass(in: Circle())
        }
        .padding(.horizontal, 16)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: settings.focus)
    }

    @ViewBuilder
    private func icon(for tab: Tab) -> some View {
        let active = isActive(tab)
        if tab.id == "me", let avatar = page.avatarURL {
            AsyncImage(url: avatar) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.15)
            }
            .frame(width: 27, height: 27)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(active ? settings.accent.lightColor : Color.clear, lineWidth: 2))
        } else {
            Image(systemName: active ? tab.iconOn : tab.icon)
                .font(.system(size: 20, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? settings.accent.lightColor : Color.white.opacity(0.9))
                .shadow(color: active ? settings.accent.color.opacity(0.6) : Color.clear, radius: 6)
                .overlay(alignment: .topTrailing) {
                    if tab.id == "dm" && page.dmBadge > 0 {
                        Text("\(min(page.dmBadge, 99))")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(settings.accent.color))
                            .offset(x: 10, y: -7)
                    }
                }
        }
    }
}

/// The Lumen ring: tap for focus mode, long-press for settings.
struct RingButton: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(settings.focus ? settings.accent.lightColor : Color.white.opacity(0.92), lineWidth: 2.2)
                .frame(width: 24, height: 24)
            Circle()
                .fill(settings.accent.color)
                .frame(width: 10, height: 10)
                .shadow(color: settings.accent.color.opacity(0.9), radius: 6)
                .scaleEffect(settings.focus ? 1 : 0.001)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Circle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) {
                settings.focus.toggle()
            }
            page.toast(settings.focus ? "Focus on" : "Focus off")
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            page.showSettings = true
        }
        .accessibilityLabel("Focus mode. Long-press for Lumen settings.")
    }
}

// MARK: - Settings sheet

struct SettingsSheet: View {
    @EnvironmentObject var settings: LumenSettings
    @Environment(\.dismiss) private var dismiss
    @State private var status = UserDefaults.standard.string(forKey: "lumen.lastPoll") ?? "Not checked yet"
    @State private var warnings = ""
    @State private var checking = false

    var body: some View {
        NavigationStack {
            List {
                Section("Accent") {
                    HStack(spacing: 12) {
                        ForEach(Accent.allCases) { accent in
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.2)) { settings.accent = accent }
                            } label: {
                                Circle()
                                    .fill(accent.color)
                                    .frame(width: 34, height: 34)
                                    .padding(4)
                                    .overlay(Circle().strokeBorder(Color.white, lineWidth: settings.accent == accent ? 2 : 0))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(accent.name)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }

                Section {
                    Toggle("Focus mode", isOn: $settings.focus)
                    Toggle("Card-style feed", isOn: $settings.cardFeed)
                } header: {
                    Text("Feed")
                } footer: {
                    Text("Focus mode hides Reels, Explore, and suggested and sponsored posts. Tap the ring to switch it quickly.")
                }

                Section {
                    Toggle("Block Meta tracking", isOn: $settings.blockTracking)
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Blocks Instagram's analytics and logging requests. Turn it off if something stops loading.")
                }

                Section {
                    Toggle("DM alerts", isOn: $settings.dmAlerts)
                    Button {
                        check()
                    } label: {
                        HStack {
                            Text("Check messages now")
                            Spacer()
                            if checking { ProgressView() }
                        }
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text([status, warnings].filter { !$0.isEmpty }.joined(separator: "\n\n"))
                }
            }
            .tint(settings.accent.color)
            .navigationTitle("Lumen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await refreshWarnings() }
        }
        .preferredColorScheme(.dark)
    }

    private func check() {
        checking = true
        Task {
            let result = await NotificationPoller.shared.poll(manual: true)
            await MainActor.run {
                status = result
                checking = false
            }
        }
    }

    private func refreshWarnings() async {
        let current = await UNUserNotificationCenter.current().notificationSettings()
        var notes: [String] = []
        if current.authorizationStatus == .denied {
            notes.append("Notifications are off for Lumen. Turn them on in iOS Settings > Lumen > Notifications.")
        }
        if UIApplication.shared.backgroundRefreshStatus != .available {
            notes.append("Background App Refresh is off for Lumen, so alerts only arrive when you open the app.")
        }
        warnings = notes.joined(separator: "\n")
    }
}

// MARK: - Splash

struct SplashView: View {
    @EnvironmentObject var settings: LumenSettings
    @State private var drawn: CGFloat = 0
    @State private var pulse = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Circle()
                .fill(RadialGradient(colors: [settings.accent.color.opacity(0.5), Color.clear],
                                     center: .center, startRadius: 4, endRadius: 170))
                .frame(width: 340, height: 340)
                .blur(radius: 28)
                .scaleEffect(pulse ? 1.08 : 0.92)
                .opacity(pulse ? 1 : 0.7)

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .trim(from: 0, to: drawn)
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 92, height: 92)
                    Circle()
                        .fill(RadialGradient(colors: [settings.accent.color.opacity(0.75), Color.clear],
                                             center: .center, startRadius: 2, endRadius: 34))
                        .frame(width: 68, height: 68)
                        .scaleEffect(pulse ? 1.0 : 0.8)
                }
                Text("L U M E N")
                    .font(.system(size: 14, weight: .ultraLight))
                    .foregroundColor(Color.white.opacity(0.85))
                    .opacity(Double(drawn))
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1)) { drawn = 1 }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Offline

struct OfflineView: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 2, dash: [3, 6]))
                        .frame(width: 84, height: 84)
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                Text("You're offline")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white)
                Text("Lumen reconnects by itself when you're back online.")
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    page.retry()
                } label: {
                    Text("Try again")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(settings.accent.color))
                }
                .padding(.top, 8)
            }
            .padding(32)
        }
    }
}

// MARK: - Zoom viewer

struct ZoomViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image = image {
                ZoomableImage(image: image) { dismiss() }
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(Color.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 38, height: 38)
                    .lumenGlass(in: Circle())
            }
            .padding(.trailing, 18)
            .padding(.top, 8)
        }
        .task {
            if let result = try? await URLSession.shared.data(from: url) {
                image = UIImage(data: result.0)
            }
        }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDismiss: onDismiss) }

    func makeUIView(context: Context) -> ZoomScrollView {
        let scroll = ZoomScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        scroll.addSubview(imageView)
        scroll.imageView = imageView
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ uiView: ZoomScrollView, context: Context) {}

    final class ZoomScrollView: UIScrollView {
        weak var imageView: UIImageView?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard zoomScale == 1, let imageView = imageView, imageView.frame.size != bounds.size else { return }
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let onDismiss: () -> Void

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomScrollView)?.imageView
        }

        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? ZoomScrollView, let imageView = scroll.imageView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
                return
            }
            let point = gesture.location(in: imageView)
            let width = scroll.bounds.width / 2.5
            let height = scroll.bounds.height / 2.5
            scroll.zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            // Swipe down (or up) at normal size closes the viewer.
            if scrollView.zoomScale <= 1.01 && abs(scrollView.contentOffset.y) > 110 {
                onDismiss()
            }
        }
    }
}


// MARK: - Loading and notices

/// Shown over a tab while it loads for the first time.
struct TabLoader: View {
    @EnvironmentObject var settings: LumenSettings
    @State private var spin = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(settings.accent.lightColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: 30, height: 30)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
        }
        .allowsHitTesting(false)
        .onAppear { spin = true }
    }
}

/// Small native notice capsule (used where no web page is on screen).
struct NoticeView: View {
    let text: String
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .lumenGlass(in: Capsule())
            .overlay(Capsule().strokeBorder(settings.accent.color.opacity(0.45), lineWidth: 0.5))
            .allowsHitTesting(false)
    }
}
