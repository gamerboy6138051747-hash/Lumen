import SwiftUI
import UIKit
import WebKit

// MARK: - Model

/// One chat as Instagram's own inbox lists it.
struct InboxThread: Identifiable, Equatable {
    let title: String
    let preview: String
    let avatar: URL?
    let unread: Bool

    var id: String { title }
}

/// Lumen's own inbox organisation, kept on this phone only.
final class InboxStore: ObservableObject {
    static let shared = InboxStore()
    private let store = UserDefaults.standard

    @Published var pinned: [String] { didSet { store.set(pinned, forKey: "lumen.inbox.pinned") } }
    @Published var hidden: [String] { didSet { store.set(hidden, forKey: "lumen.inbox.hidden") } }
    @Published var categories: [String] { didSet { store.set(categories, forKey: "lumen.inbox.categories") } }
    @Published var assignment: [String: String] { didSet { store.set(assignment, forKey: "lumen.inbox.assignment") } }
    @Published var hideAll: Bool { didSet { store.set(hideAll, forKey: "lumen.inbox.hideAll") } }
    /// Chat name -> Instagram's chat address, learned the first time a chat opens.
    var threadIDs: [String: String] { didSet { store.set(threadIDs, forKey: "lumen.inbox.ids") } }

    private init() {
        let d = UserDefaults.standard
        pinned = d.stringArray(forKey: "lumen.inbox.pinned") ?? []
        hidden = d.stringArray(forKey: "lumen.inbox.hidden") ?? []
        categories = d.stringArray(forKey: "lumen.inbox.categories") ?? ["Friends", "Family", "Work"]
        assignment = d.dictionary(forKey: "lumen.inbox.assignment") as? [String: String] ?? [:]
        hideAll = d.bool(forKey: "lumen.inbox.hideAll")
        threadIDs = d.dictionary(forKey: "lumen.inbox.ids") as? [String: String] ?? [:]
    }

    func togglePin(_ title: String) {
        if let i = pinned.firstIndex(of: title) { pinned.remove(at: i) } else { pinned.insert(title, at: 0) }
    }

    func toggleHide(_ title: String) {
        if let i = hidden.firstIndex(of: title) { hidden.remove(at: i) } else { hidden.append(title) }
    }

    func assign(_ title: String, to category: String?) {
        assignment[title] = category
    }

    func addCategory(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !categories.contains(clean) else { return }
        categories.append(clean)
    }

    func removeCategory(_ name: String) {
        categories.removeAll { $0 == name }
        assignment = assignment.filter { $0.value != name }
    }
}

/// An open chat window, kept alive while it's open.
final class ChatSession: Identifiable {
    let id = UUID()
    let title: String
    let avatar: URL?
    let webView: WKWebView

    init(title: String, avatar: URL?, webView: WKWebView) {
        self.title = title
        self.avatar = avatar
        self.webView = webView
    }
}

enum InboxFilter: Hashable {
    case all, unread, pinned, hidden
    case category(String)
}

// MARK: - Inbox

struct InboxScreen: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @ObservedObject private var store = InboxStore.shared
    @State private var filter: InboxFilter = .all
    @State private var addingCategory = false
    @State private var newCategory = ""
    @State private var pendingAssign: String?

    private var theme: LumenTheme { settings.theme }

    private var visible: [InboxThread] {
        let hidden = Set(store.hidden)
        let list: [InboxThread]
        switch filter {
        case .all: list = page.inbox.filter { !hidden.contains($0.title) }
        case .unread: list = page.inbox.filter { $0.unread && !hidden.contains($0.title) }
        case .pinned: list = page.inbox.filter { store.pinned.contains($0.title) }
        case .hidden: list = page.inbox.filter { hidden.contains($0.title) }
        case .category(let name): list = page.inbox.filter { store.assignment[$0.title] == name && !hidden.contains($0.title) }
        }
        let pins = store.pinned
        return list.enumerated()
            .sorted { l, r in
                let lp = pins.firstIndex(of: l.element.title) ?? Int.max
                let rp = pins.firstIndex(of: r.element.title) ?? Int.max
                return lp != rp ? lp < rp : l.offset < r.offset
            }
            .map { $0.element }
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                chips
                if store.hideAll {
                    hiddenState
                } else if page.inbox.isEmpty {
                    TabLoader()
                } else {
                    list
                }
            }
        }
        .alert("New category", isPresented: $addingCategory) {
            TextField("Name", text: $newCategory)
            Button("Add") {
                store.addCategory(newCategory)
                if let title = pendingAssign { store.assign(title, to: newCategory.trimmingCharacters(in: .whitespaces)) }
                newCategory = ""
                pendingAssign = nil
            }
            Button("Cancel", role: .cancel) {
                newCategory = ""
                pendingAssign = nil
            }
        }
    }

    // MARK: Header and filters

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                if theme.isOverride {
                    Text("COMMS // SECURE")
                        .font(.custom("AvenirNextCondensed-DemiBold", size: 10))
                        .tracking(2)
                        .foregroundStyle(settings.accent.color)
                }
                Text(theme.label("Messages"))
                    .font(theme.display(28))
                    .tracking(theme.isOverride ? 2 : 0)
                    .foregroundStyle(Color.white)
            }
            Spacer()
            headerButton(store.hideAll ? "eye" : "eye.slash") {
                withAnimation(.easeInOut(duration: 0.2)) { store.hideAll.toggle() }
            }
            headerButton("tray") {
                page.openChat(title: "Requests", path: "/direct/requests/")
            }
            headerButton("square.and.pencil") {
                page.openChat(title: "New message", path: "/direct/new/")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func headerButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 38, height: 38)
                .themedPanel(Circle())
        }
        .buttonStyle(.plain)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", .all)
                chip("Unread", .unread)
                chip("Pinned", .pinned)
                ForEach(store.categories, id: \.self) { name in
                    chip(name, .category(name))
                        .contextMenu {
                            Button(role: .destructive) {
                                if filter == .category(name) { filter = .all }
                                store.removeCategory(name)
                            } label: {
                                Label("Delete category", systemImage: "trash")
                            }
                        }
                }
                chip(store.hidden.isEmpty ? "Hidden" : "Hidden \(store.hidden.count)", .hidden)
                Button {
                    pendingAssign = nil
                    addingCategory = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 32, height: 32)
                        .background((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())).fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func chip(_ text: String, _ value: InboxFilter) -> some View {
        let selected = filter == value
        let shape = theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeInOut(duration: 0.18)) { filter = value }
        } label: {
            Text(theme.label(text))
                .font(theme.body(13, .semibold))
                .tracking(theme.isOverride ? 1.2 : 0)
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(shape.fill(selected ? settings.accent.lightColor : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    // MARK: List

    private var list: some View {
        let rows = visible
        return List {
            ForEach(rows) { thread in
                let isPinned = store.pinned.contains(thread.title)
                let isHidden = store.hidden.contains(thread.title)
                InboxRow(thread: thread, pinned: isPinned, category: store.assignment[thread.title])
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        page.openChat(thread)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            withAnimation { store.togglePin(thread.title) }
                        } label: {
                            Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
                        }
                        .tint(settings.accent.color)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            withAnimation { store.toggleHide(thread.title) }
                        } label: {
                            Label(isHidden ? "Unhide" : "Hide", systemImage: isHidden ? "eye" : "eye.slash")
                        }
                        .tint(Color.gray)
                    }
                    .contextMenu {
                        Button {
                            withAnimation { store.togglePin(thread.title) }
                        } label: {
                            Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
                        }
                        Button {
                            withAnimation { store.toggleHide(thread.title) }
                        } label: {
                            Label(isHidden ? "Unhide" : "Hide", systemImage: isHidden ? "eye" : "eye.slash")
                        }
                        Menu {
                            ForEach(store.categories, id: \.self) { name in
                                Button(name) { store.assign(thread.title, to: name) }
                            }
                            Button("No category") { store.assign(thread.title, to: nil) }
                            Button("New category\u{2026}") {
                                pendingAssign = thread.title
                                addingCategory = true
                            }
                        } label: {
                            Label("Move to", systemImage: "folder")
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                    .onAppear {
                        if thread.id == rows.last?.id { page.moreInbox() }
                    }
            }
            Color.clear
                .frame(height: 90)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var hiddenState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "eye.slash")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.white.opacity(0.7))
            Text(theme.isOverride ? "COMMS MASKED" : "Inbox hidden")
                .font(theme.display(20))
                .tracking(theme.isOverride ? 2 : 0)
                .foregroundStyle(Color.white)
            Text("Hold to reveal")
                .font(theme.body(14))
                .foregroundStyle(Color.white.opacity(0.5))
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.6) {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            withAnimation(.easeInOut(duration: 0.25)) { store.hideAll = false }
        }
    }
}

struct InboxRow: View {
    let thread: InboxThread
    let pinned: Bool
    let category: String?
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        let theme = settings.theme
        let shape = theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle())
        HStack(spacing: 12) {
            AsyncImage(url: thread.avatar) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.12)
            }
            .frame(width: 52, height: 52)
            .clipShape(shape)
            .overlay {
                if theme.isOverride {
                    CornerBrackets(length: 7)
                        .stroke(thread.unread ? settings.accent.color : Color.white.opacity(0.35), lineWidth: 1.2)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(theme.isOverride ? thread.title.uppercased() : thread.title)
                        .font(theme.isOverride ? theme.display(17) : theme.body(16, thread.unread ? .bold : .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(settings.accent.color)
                    }
                }
                Text(thread.preview)
                    .font(theme.body(14, thread.unread ? .semibold : .regular))
                    .foregroundStyle(Color.white.opacity(thread.unread ? 0.9 : 0.55))
                    .lineLimit(1)
                if let category = category {
                    Text(theme.isOverride ? "[\(category.uppercased())]" : category)
                        .font(theme.body(11, .semibold))
                        .tracking(theme.isOverride ? 1 : 0)
                        .foregroundStyle(settings.accent.lightColor)
                        .padding(.horizontal, theme.isOverride ? 0 : 7)
                        .padding(.vertical, theme.isOverride ? 0 : 2)
                        .background {
                            if !theme.isOverride {
                                Capsule().fill(settings.accent.color.opacity(0.18))
                            }
                        }
                }
            }
            Spacer(minLength: 4)
            if thread.unread {
                shape
                    .fill(settings.accent.color)
                    .frame(width: 9, height: 9)
                    .shadow(color: settings.accent.color.opacity(0.8), radius: 4)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, theme.isOverride ? 8 : 0)
        .background {
            if theme.isOverride {
                Rectangle().fill(Color.white.opacity(0.03))
            }
        }
    }
}

// MARK: - Chat heads (several chats open at once)

struct ChatHeads: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @State private var position = CGPoint(x: -1, y: 220)
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let x = position.x < 0 ? geo.size.width - 40 : position.x
            ZStack(alignment: .topTrailing) {
                ForEach(Array(page.chats.suffix(3).enumerated()), id: \.element.id) { index, chat in
                    head(chat)
                        .offset(x: CGFloat(index) * -7, y: CGFloat(index) * 7)
                }
                if page.chats.count > 1 {
                    Text("\(page.chats.count)")
                        .font(settings.theme.body(11, .bold))
                        .foregroundStyle(Color.black)
                        .frame(minWidth: 18, minHeight: 18)
                        .background((settings.theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle())).fill(settings.accent.lightColor))
                        .offset(x: 4, y: -4)
                }
            }
            .position(x: x + drag.width, y: position.y + drag.height)
            .gesture(
                DragGesture()
                    .onChanged { drag = $0.translation }
                    .onEnded { value in
                        let endX = x + value.translation.width
                        let snapX = endX < geo.size.width / 2 ? 40 : geo.size.width - 40
                        let endY = min(max(position.y + value.translation.height, 80), geo.size.height - 170)
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                            position = CGPoint(x: snapX, y: endY)
                            drag = .zero
                        }
                    }
            )
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    page.expandedChat = page.chats.last?.id
                }
            }
        }
    }

    private func head(_ chat: ChatSession) -> some View {
        let shape = settings.theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle())
        return AsyncImage(url: chat.avatar) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                Color(white: 0.18)
                Image(systemName: "paperplane.fill")
                    .foregroundStyle(Color.white.opacity(0.8))
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(shape)
        .overlay(shape.stroke(settings.accent.color, lineWidth: 2))
        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
    }
}

// MARK: - Chat panel

struct ChatPanel: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings

    var body: some View {
        if let current = page.chats.first(where: { $0.id == page.expandedChat }) {
            let theme = settings.theme
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { minimize() }
                VStack(spacing: 0) {
                    strip(current)
                    ChatWebViewHost(webView: current.webView)
                        .id(current.id)
                }
                .background(theme.background)
                .clipShape(theme.isOverride ? AnyShape(Rectangle()) : AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
                .overlay {
                    if theme.isOverride {
                        CornerBrackets(length: 14).stroke(settings.accent.color, lineWidth: 1.5)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 4)
            }
        }
    }

    private func minimize() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { page.expandedChat = nil }
    }

    private func strip(_ current: ChatSession) -> some View {
        let theme = settings.theme
        let shape = theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(page.chats) { chat in
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            page.expandedChat = chat.id
                        } label: {
                            HStack(spacing: 6) {
                                AsyncImage(url: chat.avatar) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Color.white.opacity(0.15)
                                }
                                .frame(width: 24, height: 24)
                                .clipShape(theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
                                Text(theme.label(chat.title.components(separatedBy: " ").first ?? chat.title))
                                    .font(theme.body(13, .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(shape.fill(chat.id == current.id ? settings.accent.color.opacity(0.3) : Color.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button {
                minimize()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 34, height: 34)
                    .themedPanel(Circle())
            }
            .buttonStyle(.plain)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { page.closeChat(current.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 34, height: 34)
                    .themedPanel(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
    }
}

/// Shows an open chat's live page inside the panel.
struct ChatWebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if webView.superview !== container { attach(to: container) }
    }

    private func attach(to container: UIView) {
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}


// MARK: - Extras over Instagram's real inbox (v7)

/// A small themed bar above the tab bar while the real inbox is open:
/// filters, hide-all, and a row of pinned chats. Long-pressing a chat in
/// the list opens Lumen's chat menu (pin, hide, categorise).
struct InboxExtras: View {
    @EnvironmentObject var page: PageModel
    @EnvironmentObject var settings: LumenSettings
    @ObservedObject private var store = InboxStore.shared
    @State private var newCategory = ""

    private var theme: LumenTheme { settings.theme }

    var body: some View {
        VStack(spacing: 8) {
            if !store.pinned.isEmpty {
                pinnedStrip
            }
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("All", .all)
                        chip("Unread", .unread)
                        chip("Pinned", .pinned)
                        ForEach(store.categories, id: \.self) { name in
                            chip(name, .category(name))
                                .contextMenu {
                                    Button(role: .destructive) {
                                        if page.inboxFilter == .category(name) { page.inboxFilter = .all }
                                        store.removeCategory(name)
                                    } label: {
                                        Label("Delete category", systemImage: "trash")
                                    }
                                }
                        }
                        chip(store.hidden.isEmpty ? "Hidden" : "Hidden \(store.hidden.count)", .hidden)
                        Button {
                            page.categoryPrompt = ""
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 30, height: 30)
                                .background((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 2)
                }
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.easeInOut(duration: 0.2)) { store.hideAll.toggle() }
                } label: {
                    Image(systemName: store.hideAll ? "eye" : "eye.slash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(store.hideAll ? settings.accent.lightColor : Color.white)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .themedPanel(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12)
        .onAppear { page.applyInboxFilter() }
        .onChange(of: page.inboxFilter) { _ in page.applyInboxFilter() }
        .onChange(of: store.pinned) { _ in page.applyInboxFilter() }
        .onChange(of: store.hidden) { _ in page.applyInboxFilter() }
        .onChange(of: store.assignment) { _ in page.applyInboxFilter() }
    }

    private var pinnedStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(store.pinned, id: \.self) { title in
                    let thread = page.inbox.first { $0.title == title }
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        page.openRow(title)
                    } label: {
                        VStack(spacing: 3) {
                            AsyncImage(url: thread?.avatar) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.white.opacity(0.12)
                            }
                            .frame(width: 40, height: 40)
                            .clipShape(theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
                            .overlay((theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Circle()))
                                .stroke(thread?.unread == true ? settings.accent.color : Color.white.opacity(0.25), lineWidth: 1.5))
                            Text(theme.label(title.components(separatedBy: " ").first ?? title))
                                .font(theme.body(10, .semibold))
                                .foregroundStyle(Color.white.opacity(0.85))
                                .lineLimit(1)
                                .frame(maxWidth: 52)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func chip(_ text: String, _ value: InboxFilter) -> some View {
        let selected = page.inboxFilter == value
        let shape = theme.isOverride ? AnyShape(Rectangle()) : AnyShape(Capsule())
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            page.inboxFilter = value
        } label: {
            Text(theme.label(text))
                .font(theme.body(12, .semibold))
                .tracking(theme.isOverride ? 1.1 : 0)
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(shape.fill(selected ? settings.accent.lightColor : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

/// Covers the inbox while "hide all" is on.
struct InboxMask: View {
    @EnvironmentObject var settings: LumenSettings
    @ObservedObject private var store = InboxStore.shared

    var body: some View {
        let theme = settings.theme
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "eye.slash")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.white.opacity(0.7))
            Text(theme.isOverride ? "COMMS MASKED" : "Inbox hidden")
                .font(theme.display(20))
                .tracking(theme.isOverride ? 2 : 0)
                .foregroundStyle(Color.white)
            Text("Hold to reveal")
                .font(theme.body(14))
                .foregroundStyle(Color.white.opacity(0.5))
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.6) {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            withAnimation(.easeInOut(duration: 0.25)) { store.hideAll = false }
        }
    }
}
