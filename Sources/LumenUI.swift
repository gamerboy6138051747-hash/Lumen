import SwiftUI
import UIKit
import UserNotifications
import WebKit

// MARK: - Theme and accent

enum LumenTheme: String, CaseIterable, Identifiable {
    case lumen, override

    var id: String { rawValue }
    var name: String { self == .lumen ? "Lumen" : "Override" }
    var isOverride: Bool { self == .override }

    /// Charcoal for Override, pure black for Lumen.
    var background: Color {
        isOverride ? Color(red: 0.047, green: 0.055, blue: 0.063) : Color.black
    }

    /// Headings: rounded for Lumen, tall condensed caps for Override.
    func display(_ size: CGFloat) -> Font {
        isOverride ? .custom("Rajdhani-Bold", size: size * 1.16) : .system(size: size, weight: .bold, design: .rounded)
    }

    /// Body text: rounded for Lumen, condensed sans for Override.
    func body(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard isOverride else { return .system(size: size, weight: weight, design: .rounded) }
        let face: String
        switch weight {
        case .bold, .heavy, .black: face = "Rajdhani-Bold"
        case .semibold: face = "Rajdhani-SemiBold"
        case .medium: face = "Rajdhani-SemiBold"
        default: face = "Rajdhani-Medium"
        }
        return .custom(face, size: size * 1.12)
    }

    /// Override labels are caps with wide tracking.
    func label(_ text: String) -> String {
        isOverride ? text.uppercased() : text
    }
}

enum Accent: String, CaseIterable, Identifiable {
    case violet, teal, ice, rose, mint, graphite

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    private var rgb: [Double] {
        switch self {
        case .violet: return [124, 107, 255]
        case .teal: return [0, 196, 214]
        case .ice: return [86, 176, 255]
        case .rose: return [255, 99, 146]
        case .mint: return [54, 208, 150]
        case .graphite: return [138, 138, 156]
        }
    }

    private var lightRGB: [Double] {
        switch self {
        case .violet: return [167, 155, 255]
        case .teal: return [118, 232, 244]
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

    @Published var theme: LumenTheme { didSet { store.set(theme.rawValue, forKey: "lumen.theme") } }
    @Published var accent: Accent { didSet { store.set(accent.rawValue, forKey: "lumen.accent") } }
    @Published var focus: Bool { didSet { store.set(focus, forKey: "lumen.focus") } }
    @Published var cardFeed: Bool { didSet { store.set(cardFeed, forKey: "lumen.cards") } }
    @Published var blockTracking: Bool { didSet { store.set(blockTracking, forKey: "lumen.block") } }
    /// The menu bar is put away; a thin line at the bottom brings it back.
    @Published var barOff: Bool { didSet { store.set(barOff, forKey: "lumen.barOff") } }
    @Published var dmAlerts: Bool { didSet { store.set(dmAlerts, forKey: "lumen.dmAlerts") } }

    private init() {
        let d = UserDefaults.standard
        theme = LumenTheme(rawValue: d.string(forKey: "lumen.theme") ?? "") ?? .lumen
        accent = Accent(rawValue: d.string(forKey: "lumen.accent") ?? "") ?? .violet
        focus = d.bool(forKey: "lumen.focus")
        barOff = d.bool(forKey: "lumen.barOff")
        cardFeed = d.object(forKey: "lumen.cards") as? Bool ?? true
        blockTracking = d.object(forKey: "lumen.block") as? Bool ?? true
        dmAlerts = d.object(forKey: "lumen.dmAlerts") as? Bool ?? true
    }
}

// MARK: - Surfaces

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

    /// Glass in Lumen; a charcoal panel with corner brackets in Override.
    func themedPanel<S: Shape>(_ shape: S) -> some View {
        modifier(ThemedPanel(shape: shape))
    }
}

/// Four L-shaped corners, the Override frame.
struct CornerBrackets: Shape {
    var length: CGFloat = 8

    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = min(length, r.width / 3, r.height / 3)
        p.move(to: CGPoint(x: r.minX, y: r.minY + l))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

struct ThemedPanel<S: Shape>: ViewModifier {
    let shape: S
    @EnvironmentObject var settings: LumenSettings

    @ViewBuilder
    func body(content: Content) -> some View {
        if settings.theme.isOverride {
            content
                .background(Rectangle().fill(Color(red: 0.07, green: 0.08, blue: 0.09).opacity(0.94)))
                .overlay(Rectangle().stroke(Color.white.opacity(0.1), lineWidth: 1))
                .overlay(CornerBrackets().stroke(settings.accent.color, lineWidth: 1.5))
        } else {
            content.lumenGlass(in: shape)
        }
    }
}

/// Faint scanline texture for Override.
struct Scanlines: View {
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            while y < size.height {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                             with: .color(Color.white.opacity(0.03)))
                y += 3
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// A short horizontal-slice glitch when switching sections in Override.
struct GlitchFlash: View {
    let trigger: String
    @EnvironmentObject var settings: LumenSettings
    @State private var on = false
    @State private var seed = 0

    var body: some View {
        Canvas { context, size in
            guard on else { return }
            var generator = SystemRandomNumberGenerator()
            for i in 0..<8 {
                let height = CGFloat(Int.random(in: 2...14, using: &generator))
                let y = CGFloat(Int.random(in: 0...max(1, Int(size.height)), using: &generator))
                let shift = CGFloat(Int.random(in: -36...36, using: &generator))
                let tint = i % 3 == 0 ? Color(red: 1, green: 0.25, blue: 0.35) : (i % 2 == 0 ? settings.accent.color : Color.white)
                context.fill(Path(CGRect(x: shift, y: y, width: size.width, height: height)),
                             with: .color(tint.opacity(0.16)))
            }
            _ = seed
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: trigger) { _ in
            guard settings.theme.isOverride else { return }
            seed += 1
            on = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { seed += 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { on = false }
        }
    }
}

// MARK: - Native tab bar

/// "Add to story" and "New post" on a long-press of the profile tab.
struct StoryShortcut: ViewModifier {
    let enabled: Bool
    let story: () -> Void
    let post: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button(action: story) {
                    Label("Add to story", systemImage: "plus.circle")
                }
                Button(action: post) {
                    Label("New post", systemImage: "square.and.pencil")
                }
            }
        } else {
            content
        }
    }
}

/// What's left of the menu bar while it's put away. Tap or swipe up to bring
/// it back, long-press for settings.
struct BarHandle: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        (settings.theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule()))
            .fill(settings.theme.isOverride ? settings.accent.lightColor.opacity(0.7) : Color.white.opacity(0.5))
            .frame(width: 44, height: settings.theme.isOverride ? 2.5 : 4)
            .shadow(color: Color.black.opacity(0.6), radius: 3)
            .frame(width: 150, height: 28)
            .contentShape(Rectangle())
            .onTapGesture(perform: show)
            .onLongPressGesture(minimumDuration: 0.4) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                page.showSettings = true
            }
            .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { drag in
                if drag.translation.height < -12 { show() }
            })
            .accessibilityLabel("Show menu bar")
            .accessibilityAddTraits(.isButton)
    }

    private func show() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        page.barHidden = false
        settings.barOff = false
    }
}

struct NativeTabBar: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @Namespace private var glide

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
                    // Long-press your profile picture: Lumen's composer.
                    .modifier(StoryShortcut(enabled: tab.id == "me",
                                            story: { page.composer = ComposerRequest(mode: .story) },
                                            post: { page.composer = ComposerRequest(mode: .post) }))
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 54)
            .themedPanel(Capsule())
            .shadow(color: Color.black.opacity(0.35), radius: 16, y: 6)

            RingButton()
                .frame(width: 54, height: 54)
                .themedPanel(Circle())
                .shadow(color: Color.black.opacity(0.35), radius: 16, y: 6)
        }
        .padding(.horizontal, 16)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: settings.focus)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: page.activeTab)
    }

    @ViewBuilder
    private func icon(for tab: Tab) -> some View {
        let active = tab.id == page.activeTab
        let override = settings.theme.isOverride
        VStack(spacing: 4) {
            if tab.id == "me", let avatar = page.avatarImage {
                Image(uiImage: avatar)
                    .resizable()
                    .scaledToFill()
                .frame(width: 27, height: 27)
                .clipShape(override ? AnyShape(Rectangle()) : AnyShape(Circle()))
                .overlay((override ? AnyShape(Rectangle()) : AnyShape(Circle()))
                    .stroke(active ? settings.accent.lightColor : Color.clear, lineWidth: 2))
            } else {
                Image(systemName: active ? tab.iconOn : tab.icon)
                    .font(.system(size: 20, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? settings.accent.lightColor : Color.white.opacity(0.9))
                    .shadow(color: active ? settings.accent.color.opacity(0.6) : Color.clear, radius: 6)
                    .overlay(alignment: .topTrailing) {
                        if tab.id == "dm" && page.dmBadge > 0 {
                            Text("\(min(page.dmBadge, 99))")
                                .font(settings.theme.body(10, .bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(override ? AnyShape(Rectangle()) : AnyShape(Capsule()))
                                .foregroundColor(settings.accent.color)
                                .background((override ? AnyShape(Rectangle()) : AnyShape(Capsule())).fill(settings.accent.color))
                                .offset(x: 10, y: -7)
                        }
                    }
            }
            if override {
                ZStack {
                    Color.clear.frame(width: 16, height: 2)
                    if active {
                        Rectangle()
                            .fill(settings.accent.color)
                            .frame(width: 16, height: 2)
                            .matchedGeometryEffect(id: "glide-o", in: glide)
                    }
                }
            }
        }
        .frame(width: 52, height: 38)
        .background {
            // The highlight glides between tabs.
            if active && !override {
                Capsule()
                    .fill(settings.accent.color.opacity(0.2))
                    .overlay(Capsule().stroke(settings.accent.lightColor.opacity(0.25), lineWidth: 0.5))
                    .matchedGeometryEffect(id: "glide", in: glide)
            }
        }
        .scaleEffect(active ? 1 : 0.94)
    }
}

/// The ring (a diamond reticle in Override): tap for focus mode,
/// long-press for settings.
struct RingButton: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        ZStack {
            if settings.theme.isOverride {
                Rectangle()
                    .stroke(settings.focus ? settings.accent.lightColor : Color.white.opacity(0.92), lineWidth: 1.8)
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(45))
                Rectangle()
                    .fill(settings.accent.color)
                    .frame(width: 7, height: 7)
                    .rotationEffect(.degrees(45))
                    .shadow(color: settings.accent.color.opacity(0.9), radius: 6)
                    .scaleEffect(settings.focus ? 1 : 0.001)
            } else {
                Circle()
                    .strokeBorder(settings.focus ? settings.accent.lightColor : Color.white.opacity(0.92), lineWidth: 2.2)
                    .frame(width: 24, height: 24)
                Circle()
                    .fill(settings.accent.color)
                    .frame(width: 10, height: 10)
                    .shadow(color: settings.accent.color.opacity(0.9), radius: 6)
                    .scaleEffect(settings.focus ? 1 : 0.001)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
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
    @State private var bgStatus = UserDefaults.standard.string(forKey: "lumen.lastBackgroundPoll")
        ?? "Background: no check yet"
    @State private var warnings = ""
    @State private var checking = false

    var body: some View {
        NavigationStack {
            List {
                Section("Theme") {
                    Picker("Theme", selection: Binding(
                        get: { settings.theme },
                        set: { newTheme in
                            UISelectionFeedbackGenerator().selectionChanged()
                            settings.theme = newTheme
                            if newTheme.isOverride && settings.accent == .violet { settings.accent = .teal }
                            if !newTheme.isOverride && settings.accent == .teal { settings.accent = .violet }
                        })) {
                        ForEach(LumenTheme.allCases) { theme in
                            Text(theme.name).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Accent") {
                    HStack(spacing: 10) {
                        ForEach(Accent.allCases) { accent in
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.2)) { settings.accent = accent }
                            } label: {
                                (settings.theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
                                    .fill(accent.color)
                                    .frame(width: 32, height: 32)
                                    .padding(4)
                                    .overlay((settings.theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
                                        .stroke(Color.white, lineWidth: settings.accent == accent ? 2 : 0))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(accent.name)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }

                Section {
                    Toggle("Hide menu bar", isOn: $settings.barOff)
                } footer: {
                    Text("Or swipe the bar down. Tap the line at the bottom to bring it back; swiping sideways still switches tabs.")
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
                    NavigationLink("What Instagram sees") {
                        ExposureView().environmentObject(settings)
                    }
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
                    Text([status, bgStatus, warnings].filter { !$0.isEmpty }.joined(separator: "\n\n"))
                }
            }
            .font(settings.theme.body(16))
            .tint(settings.accent.color)
            .scrollContentBackground(settings.theme.isOverride ? .hidden : .automatic)
            .background(settings.theme.isOverride ? LumenTheme.override.background : Color.clear)
            .navigationTitle(settings.theme.label("Lumen"))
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

    var body: some View {
        if settings.theme.isOverride {
            OverrideSplash()
        } else {
            LumenSplash()
        }
    }
}

struct LumenSplash: View {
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

struct OverrideSplash: View {
    @EnvironmentObject var settings: LumenSettings
    @State private var jitter = false
    @State private var typed = 0
    private let line = "ESTABLISHING SECURE LINK"

    private func logo(_ color: Color) -> some View {
        Text("LUMEN")
            .font(.custom("Rajdhani-Bold", size: 66))
            .tracking(8)
            .foregroundStyle(color)
    }

    var body: some View {
        ZStack {
            LumenTheme.override.background.ignoresSafeArea()
            Scanlines()
            CornerBrackets(length: 18)
                .stroke(settings.accent.color.opacity(0.85), lineWidth: 1.5)
                .frame(width: 250, height: 176)
            VStack(spacing: 12) {
                ZStack {
                    logo(settings.accent.color.opacity(0.75)).offset(x: jitter ? -3 : 2)
                    logo(Color(red: 1, green: 0.25, blue: 0.35).opacity(0.5)).offset(x: jitter ? 3 : -2)
                    logo(Color.white)
                }
                Text(String(line.prefix(typed)) + (typed < line.count ? "_" : ""))
                    .font(.custom("Rajdhani-SemiBold", size: 13))
                    .tracking(3)
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(height: 16)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 150, height: 2)
                    Rectangle().fill(settings.accent.color)
                        .frame(width: 150 * CGFloat(typed) / CGFloat(line.count), height: 2)
                }
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 0.12).repeatForever(autoreverses: true)) { jitter = true }
            Timer.scheduledTimer(withTimeInterval: 0.045, repeats: true) { timer in
                if typed < line.count { typed += 1 } else { timer.invalidate() }
            }
        }
    }
}

// MARK: - Offline

struct OfflineView: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        let theme = settings.theme
        ZStack {
            theme.background.ignoresSafeArea()
            if theme.isOverride { Scanlines() }
            VStack(spacing: 16) {
                ZStack {
                    if theme.isOverride {
                        CornerBrackets(length: 14).stroke(settings.accent.color, lineWidth: 1.5)
                            .frame(width: 84, height: 84)
                    } else {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 2, dash: [3, 6]))
                            .frame(width: 84, height: 84)
                    }
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                Text(theme.isOverride ? "SIGNAL LOST" : "You're offline")
                    .font(theme.display(20))
                    .foregroundStyle(Color.white)
                Text("Lumen reconnects by itself when you're back online.")
                    .font(theme.body(15))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    page.retry()
                } label: {
                    Text(theme.label("Try again"))
                        .font(theme.body(16, .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 12)
                        .background((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())).fill(settings.accent.color))
                }
                .padding(.top, 8)
            }
            .padding(32)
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
            settings.theme.background.ignoresSafeArea()
            if settings.theme.isOverride {
                VStack(spacing: 10) {
                    Rectangle()
                        .trim(from: 0, to: 0.6)
                        .stroke(settings.accent.lightColor, lineWidth: 2)
                        .frame(width: 24, height: 24)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: spin)
                    Text("LOADING")
                        .font(.custom("Rajdhani-SemiBold", size: 12))
                        .tracking(3)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
            } else {
                Circle()
                    .trim(from: 0, to: 0.7)
                    .stroke(settings.accent.lightColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 30, height: 30)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
            }
        }
        .allowsHitTesting(false)
        .onAppear { spin = true }
    }
}

/// Small native notice (used where no web page is on screen).
struct NoticeView: View {
    let text: String
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        Text(settings.theme.label(text))
            .font(settings.theme.body(14, .semibold))
            .tracking(settings.theme.isOverride ? 1.5 : 0)
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .themedPanel(Capsule())
            .allowsHitTesting(false)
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
                    .themedPanel(Circle())
            }
            .padding(.trailing, 18)
            .padding(.top, 8)
        }
        .task {
            if let data = await LumenNet.data(url) {
                image = UIImage(data: data)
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
            if scrollView.zoomScale <= 1.01 && abs(scrollView.contentOffset.y) > 110 {
                onDismiss()
            }
        }
    }
}

// MARK: - Downloads with the pages' identity

/// Network requests Lumen makes itself (your profile picture, saved reels,
/// zoomed photos) carry the same identity as the Instagram pages, Safari on
/// this iPhone, instead of announcing an app. Nothing is cached or kept.
enum LumenNet {
    /// Read from the pages once they load.
    static var userAgent: String?
    private static let session = URLSession(configuration: .ephemeral)

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let ua = userAgent { request.setValue(ua, forHTTPHeaderField: "User-Agent") }
        request.setValue("https://www.instagram.com/", forHTTPHeaderField: "Referer")
        return request
    }

    static func fetch(_ url: URL, completion: @escaping (Data?) -> Void) {
        session.dataTask(with: request(url)) { data, response, _ in
            completion(ok(response) ? data : nil)
        }.resume()
    }

    static func data(_ url: URL) async -> Data? {
        await withCheckedContinuation { continuation in
            fetch(url) { continuation.resume(returning: $0) }
        }
    }

    /// An error page is not a download.
    private static func ok(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse else { return true }
        return (200..<300).contains(http.statusCode)
    }

    /// Downloads to a temporary file. Whoever asks for it deletes it.
    static func file(_ url: URL, ext: String) async -> URL? {
        await withCheckedContinuation { continuation in
            session.downloadTask(with: request(url)) { tmp, response, _ in
                guard let tmp = tmp, ok(response) else {
                    continuation.resume(returning: nil)
                    return
                }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
                do {
                    try FileManager.default.moveItem(at: tmp, to: file)
                    continuation.resume(returning: file)
                } catch {
                    continuation.resume(returning: nil)
                }
            }.resume()
        }
    }
}

/// Where older versions kept a picture of the feed (now only cleaned up).
enum LaunchSnapshot {
    static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lumen-launch.jpg")
    }
}

// MARK: - What Instagram sees

struct ExposureRow: Identifiable {
    let id = UUID()
    let name: String
    let value: String
    let note: String
}

/// Opens a blank page with the same identity and shield as Lumen's Instagram
/// pages (nothing is loaded from the internet) and reads what any page could.
final class ExposureCheck: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var rows: [ExposureRow] = []
    @Published var done = false
    private var webView: WKWebView?

    private static let probe = #"""
    (function () {
      var r = [];
      function add(k, v, n) { r.push([k, String(v), n || '']); }
      add('Browser', navigator.userAgent, 'The same as Safari on this iPhone');
      add('Languages', (navigator.languages || []).join(', '), 'Set by Lumen');
      add('Processor cores', navigator.hardwareConcurrency, 'Set by Lumen');
      add('Screen', screen.width + ' x ' + screen.height + ' at ' + devicePixelRatio + 'x', 'Shared by every iPhone of this model');
      add('Time zone', Intl.DateTimeFormat().resolvedOptions().timeZone, 'Real, so message times stay right');
      try {
        var gl = document.createElement('canvas').getContext('webgl');
        var ext = gl && gl.getExtension('WEBGL_debug_renderer_info');
        add('Graphics', ext ? gl.getParameter(ext.UNMASKED_VENDOR_WEBGL) + ' / ' + gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : 'Hidden', 'Generic, set by Lumen');
      } catch (e) {}
      try {
        var c = document.createElement('canvas');
        c.width = 240; c.height = 48;
        var g = c.getContext('2d');
        g.fillStyle = '#f60'; g.fillRect(0, 0, 120, 24);
        g.fillStyle = '#069'; g.font = '18px Arial'; g.fillText('Lumen check 12345', 4, 30);
        var s = c.toDataURL(), h = 0;
        for (var i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0;
        add('Canvas fingerprint', (h >>> 0).toString(16), 'Scrambled by Lumen, stays the same on this install');
      } catch (e) {}
      add('Battery', navigator.getBattery ? 'Fake level, set by Lumen' : 'Not available to pages', '');
      return JSON.stringify(r);
    })()
    """#

    func run() {
        let config = WKWebViewConfiguration()
        let version = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        config.applicationNameForUserAgent = "Version/\(version) Mobile/15E148 Safari/604.1"
        if let url = Bundle.main.url(forResource: "shield", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        web.navigationDelegate = self
        webView = web
        web.loadHTMLString("<!doctype html><html><head></head><body></body></html>",
                           baseURL: URL(string: "https://www.instagram.com/"))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(Self.probe) { [weak self] result, _ in
            guard let self = self else { return }
            if let json = result as? String, let data = json.data(using: .utf8),
               let list = try? JSONSerialization.jsonObject(with: data) as? [[String]] {
                self.rows = list.compactMap { $0.count == 3 ? ExposureRow(name: $0[0], value: $0[1], note: $0[2]) : nil }
            }
            self.done = true
            self.webView = nil
        }
    }
}

struct ExposureView: View {
    @EnvironmentObject var settings: LumenSettings
    @StateObject private var check = ExposureCheck()

    var body: some View {
        List {
            Section {
                if !check.done {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                ForEach(check.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name)
                            .font(settings.theme.body(13, .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(row.value)
                            .font(settings.theme.body(15))
                            .textSelection(.enabled)
                        if !row.note.isEmpty {
                            Text(row.note)
                                .font(settings.theme.body(12))
                                .foregroundStyle(settings.accent.lightColor)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("What Instagram's page can read")
            } footer: {
                Text("No app can hide these: your IP address (your network), your Instagram account, and your iPhone model's screen size and iOS version.")
            }
        }
        .font(settings.theme.body(16))
        .scrollContentBackground(settings.theme.isOverride ? .hidden : .automatic)
        .background(settings.theme.isOverride ? LumenTheme.override.background : Color.clear)
        .navigationTitle(settings.theme.label("What Instagram sees"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !check.done && check.rows.isEmpty { check.run() } }
    }
}
