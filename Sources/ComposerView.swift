import SwiftUI
import UIKit
import PhotosUI
import PencilKit

/// Lumen's composer for stories and posts.
struct ComposerView: View {
    enum Tool: String, CaseIterable, Identifiable {
        case background, text, filter, frame, layout, sticker, draw

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .background: return "square.3.layers.3d"
            case .text: return "textformat"
            case .filter: return "camera.filters"
            case .frame: return "rectangle.portrait"
            case .layout: return "square.grid.2x2"
            case .sticker: return "face.smiling"
            case .draw: return "scribble"
            }
        }
        var name: String {
            switch self {
            case .background: return "Background"
            case .text: return "Text"
            case .filter: return "Filters"
            case .frame: return "Frame"
            case .layout: return "Layout"
            case .sticker: return "Stickers"
            case .draw: return "Draw"
            }
        }
    }

    enum PickerPurpose: Int, Identifiable {
        case start, replace, add
        var id: Int { rawValue }
    }

    enum Ink: String, CaseIterable, Identifiable {
        case pen, marker, glow, eraser
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .pen: return "pencil.tip"
            case .marker: return "paintbrush.pointed"
            case .glow: return "highlighter"
            case .eraser: return "eraser"
            }
        }
    }

    /// Where a drag, pinch or twist began. Each keeps its own start, so lifting
    /// one finger of a two-finger move doesn't make the picture jump.
    struct GestureStarts {
        var touch: CGPoint?
        var pos: CGPoint = .zero
        var offset: CGSize = .zero
        var scale: CGFloat?
        var angle: Double?
    }

    let request: ComposerRequest
    let onDone: (ComposerOutput) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var settings: LumenSettings
    @StateObject private var model: ComposerModel

    @State private var tool: Tool?
    @State private var selected: UUID?
    @State private var editing = false
    @FocusState private var typing: Bool
    @State private var picker: PickerPurpose?
    @State private var showStart = false
    @State private var drafts: [DraftInfo] = []
    @State private var subjectPreview: UIImage?
    @State private var backdropPreview: UIImage?
    @State private var palette: [UIColor] = Renderer.palette(nil)
    @State private var backdropThumbs: [Backdrop: UIImage] = [:]
    @State private var filterThumbs: [FilterLook: UIImage] = [:]
    @State private var adjusting = false
    @State private var adjustKey: AdjustKey = .brightness
    @State private var sending = false
    @State private var confirmClose = false
    @State private var ink: Ink = .pen
    @State private var inkColor: Color = .white
    @State private var photoStart = GestureStarts()
    @State private var textStart = GestureStarts()
    /// A video post as a still picture instead of a playing video.
    @State private var still = false
    @State private var saving = false
    @State private var notice: String?

    init(request: ComposerRequest, onDone: @escaping (ComposerOutput) -> Void) {
        self.request = request
        self.onDone = onDone
        let model = ComposerModel(mode: request.mode)
        if let card = request.card {
            var page = ComposerPage()
            page.card = card
            page.backdrop = .mesh
            model.pages = [page]
        }
        _model = StateObject(wrappedValue: model)
    }

    private var accent: UIColor { settings.accent.uiColor }
    private var page: ComposerPage { model.page }

    // MARK: Body

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                topBar
                GeometryReader { geo in
                    let size = canvasSize(in: geo.size)
                    canvas(size: size)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .onAppear { noteCanvas(size) }
                        .onChange(of: size) { noteCanvas($0) }
                }
                if !editing {
                    trayArea
                    toolBar
                        .disabled(!model.hasContent)
                        .opacity(model.hasContent ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .ignoresSafeArea(.keyboard)

            if editing {
                VStack(spacing: 0) {
                    Spacer()
                    textEditor
                }
            }
        }
        .overlay(alignment: .top) {
            if let notice = notice {
                NoticeView(text: notice)
                    .environmentObject(settings)
                    .padding(.top, 54)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $picker, onDismiss: pickerClosed) { purpose in
            PhotoPicker(limit: pickLimit(purpose)) { images in
                picker = nil
                guard !images.isEmpty else { return }
                showStart = false
                model.add(images, replacing: purpose != .add)
            }
            .ignoresSafeArea()
        }
        .confirmationDialog("Keep this for later?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Save draft") { saveDraftAndClose() }
            Button("Discard", role: .destructive) { dismiss() }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: subjectTaskKey) { await refreshSubject() }
        .task(id: backdropTaskKey) { await refreshBackdrop() }
        .task(id: thumbsTaskKey) { await refreshThumbs() }
        .onAppear(perform: start)
    }

    // MARK: Preview work

    private struct SubjectTask: Hashable {
        var key: SubjectKey
        var accent: String
    }

    private struct BackdropTask: Hashable {
        var key: BackdropKey
        var accent: String
        var ratio: CGFloat
    }

    private struct ThumbsTask: Hashable {
        var base: UUID?
        var tool: String
        var accent: String
        var solid: RGBA
        var ratio: CGFloat
    }

    private var subjectTaskKey: SubjectTask { SubjectTask(key: page.subjectKey, accent: settings.accent.rawValue) }
    private var backdropTaskKey: BackdropTask {
        BackdropTask(key: page.backdropKey, accent: settings.accent.rawValue, ratio: model.ratio)
    }
    private var thumbsTaskKey: ThumbsTask {
        ThumbsTask(base: page.backdropKey.base, tool: tool?.rawValue ?? "", accent: settings.accent.rawValue,
                   solid: page.solid, ratio: model.ratio)
    }

    private func refreshSubject() async {
        let current = page
        let tint = accent
        let image = await Task.detached(priority: .userInitiated) {
            Subjects.render(current, preview: true, accent: tint)
        }.value
        if !Task.isCancelled { subjectPreview = image }
    }

    private func refreshBackdrop() async {
        let current = page
        let tint = accent
        let size = CGSize(width: 540, height: (540 * model.ratio).rounded())
        let result = await Task.detached(priority: .userInitiated) { () -> (UIImage, [UIColor]) in
            let colors = Renderer.palette(current.basePreview)
            let image = Backdrops.render(current.backdrop, size: size, base: current.basePreview, palette: colors,
                                         solid: current.solid.ui, seed: current.seed, accent: tint)
            return (image, colors)
        }.value
        if !Task.isCancelled {
            backdropPreview = result.0
            palette = result.1
        }
    }

    private func refreshThumbs() async {
        guard let tool = tool, tool == .background || tool == .filter else { return }
        let current = page
        let tint = accent
        let ratio = model.ratio
        if tool == .background {
            let thumbs = await Task.detached(priority: .utility) { () -> [Backdrop: UIImage] in
                let colors = Renderer.palette(current.basePreview)
                let small = current.basePreview.map { Renderer.prepared($0, longSide: 240) }
                var out: [Backdrop: UIImage] = [:]
                for kind in Backdrop.allCases {
                    out[kind] = Backdrops.render(kind, size: CGSize(width: 90, height: (90 * ratio).rounded()), base: small,
                                                 palette: colors, solid: current.solid.ui, seed: current.seed, accent: tint)
                }
                return out
            }.value
            if !Task.isCancelled { backdropThumbs = thumbs }
        } else {
            guard let base = current.basePreview else { return }
            let thumbs = await Task.detached(priority: .utility) { () -> [FilterLook: UIImage] in
                let small = Renderer.prepared(base, longSide: 160)
                var out: [FilterLook: UIImage] = [:]
                for look in FilterLook.allCases {
                    out[look] = Filters.apply(small, look: look, strength: 1, adjust: Adjust(), accent: tint)
                }
                return out
            }.value
            if !Task.isCancelled { filterThumbs = thumbs }
        }
    }

    // MARK: Start and finish

    private func start() {
        guard request.card == nil else { return }
        drafts = DraftStore.list().filter { $0.mode == model.mode }
        if drafts.isEmpty {
            picker = .start
        } else {
            showStart = true
        }
    }

    private func pickerClosed() {
        if !model.hasContent && !showStart { dismiss() }
    }

    private func pickLimit(_ purpose: PickerPurpose) -> Int {
        switch purpose {
        case .replace:
            return model.mode == .story ? 4 : 1
        case .start:
            return model.maxPhotos
        case .add:
            return model.mode == .story ? max(1, 4 - page.photos.count) : max(1, 10 - model.pages.count)
        }
    }

    private func close() {
        endEditing()
        if model.hasContent && model.dirty {
            confirmClose = true
        } else {
            dismiss()
        }
    }

    private func thumbnail() -> UIImage? {
        guard let first = model.pages.first(where: { !$0.isEmpty }) else { return nil }
        let size = CGSize(width: 270, height: (270 * model.ratio).rounded())
        return Composite.render(first, size: size, accent: accent)
    }

    private func saveDraftAndClose() {
        DraftStore.save(model, thumb: thumbnail())
        dismiss()
    }

    /// The story comes out as a video: the post has one and you kept it moving.
    private var makesVideo: Bool {
        model.mode == .story && page.card?.video != nil && !still
    }

    private func say(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) { notice = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            guard notice == text else { return }
            withAnimation(.easeOut(duration: 0.2)) { notice = nil }
        }
    }

    /// The finished pictures, or one finished video. Empty if that failed.
    private func produce() async -> ComposerOutput {
        let pages = model.pages.filter { !$0.isEmpty }
        let size = model.pixelSize
        let tint = accent
        if makesVideo, let first = pages.first {
            let file = await Task.detached(priority: .userInitiated) {
                await StoryVideo.make(first, size: size, accent: tint)
            }.value
            return ComposerOutput(mode: .story, images: [], video: file)
        }
        let images = await Task.detached(priority: .userInitiated) {
            pages.map { Composite.render($0, size: size, accent: tint) }
        }.value
        return ComposerOutput(mode: model.mode, images: images)
    }

    private func finish() {
        endEditing()
        guard model.hasContent, !sending, !saving else { return }
        sending = true
        Task { @MainActor in
            let output = await produce()
            sending = false
            guard output.video != nil || !output.images.isEmpty else {
                say("Couldn\u{2019}t make the video. Try Still instead")
                return
            }
            if let draft = model.draftID { DraftStore.delete(draft) }
            onDone(output)
            dismiss()
        }
    }

    /// Keeps the finished story or post in Photos, to use anywhere.
    private func saveToPhotos() {
        endEditing()
        guard model.hasContent, !sending, !saving else { return }
        saving = true
        Task { @MainActor in
            let output = await produce()
            var items: [PhotoSaver.Item] = output.images.map { .image($0) }
            if let file = output.video { items = [.video(file)] }
            var problem: String? = "Couldn\u{2019}t make the video"
            if !items.isEmpty { problem = await PhotoSaver.save(items) }
            if let file = output.video { try? FileManager.default.removeItem(at: file) }
            saving = false
            say(problem ?? "Saved to Photos")
        }
    }

    // MARK: Canvas

    private func canvasSize(in space: CGSize) -> CGSize {
        let width = max(1, min(space.width, space.height / model.ratio))
        return CGSize(width: width, height: width * model.ratio)
    }

    private func noteCanvas(_ size: CGSize) {
        var p = page
        if p.drawSize == .zero || p.drawing.strokes.isEmpty, p.drawSize != size {
            p.drawSize = size
            model.pages[model.index] = p
        }
    }

    @ViewBuilder
    private func canvas(size: CGSize) -> some View {
        ZStack {
            backdropLayer(size: size)
            subjectLayer(size: size)
            ForEach(page.texts) { item in
                textLayer(item, canvas: size)
            }
            inkLayer(size: size)
            if showStart && !model.hasContent {
                startPanel
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .gesture(photoGesture(size: size))
        .onTapGesture {
            if editing { endEditing() } else { selected = nil }
        }
    }

    @ViewBuilder
    private func backdropLayer(size: CGSize) -> some View {
        if let image = backdropPreview {
            Image(uiImage: image)
                .resizable()
                .frame(width: size.width, height: size.height)
        } else {
            Color(white: 0.06)
        }
    }

    @ViewBuilder
    private func subjectLayer(size: CGSize) -> some View {
        if let subject = subjectPreview {
            let fit = Renderer.fit(subject.size, in: CGSize(width: size.width * Composite.margin,
                                                             height: size.height * Composite.margin))
            Image(uiImage: subject)
                .resizable()
                .frame(width: fit.width * page.scale, height: fit.height * page.scale)
                .shadow(color: Color.black.opacity(0.35), radius: size.width * 0.03, y: size.width * 0.016)
                .rotationEffect(.radians(page.angle))
                .offset(x: page.offset.width * size.width, y: page.offset.height * size.width)
                .allowsHitTesting(false)
        }
    }

    private func textLayer(_ item: TextItem, canvas: CGSize) -> some View {
        let art = TextArt.image(item.look)
        let unit = canvas.width / 1080
        let isSelected = selected == item.id
        return Image(uiImage: art)
            .resizable()
            .frame(width: art.size.width * unit * item.scale, height: art.size.height * unit * item.scale)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(isSelected ? 0.7 : 0), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .contentShape(Rectangle())
            .gesture(textGesture(item, canvas: canvas))
            .onTapGesture {
                if selected == item.id {
                    editing = true
                    typing = true
                } else {
                    endEditing()
                    selected = item.id
                    tool = .text
                }
            }
            .rotationEffect(.radians(item.angle))
            .position(x: item.pos.x * canvas.width, y: item.pos.y * canvas.height)
            .allowsHitTesting(tool != .draw)
    }

    @ViewBuilder
    private func inkLayer(size: CGSize) -> some View {
        let drawSize = page.drawSize == .zero ? size : page.drawSize
        let factor = size.width / max(1, drawSize.width)
        InkCanvas(drawing: Binding(get: { page.drawing }, set: { drawing in
            var p = page
            p.drawing = drawing
            if p.drawSize == .zero { p.drawSize = size }
            model.page = p
        }), tool: pkTool, active: tool == .draw)
            // Each picture of a post keeps its own drawing.
            .id(page.id)
            .frame(width: drawSize.width, height: drawSize.height)
            .scaleEffect(factor, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(tool == .draw)
    }

    private var pkTool: PKTool {
        let color = UIColor(inkColor)
        switch ink {
        case .pen: return PKInkingTool(.pen, color: color, width: 6)
        case .marker: return PKInkingTool(.marker, color: color, width: 16)
        case .glow: return PKInkingTool(.marker, color: color.withAlphaComponent(0.4), width: 34)
        case .eraser: return PKEraserTool(.vector)
        }
    }

    private func photoGesture(size: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard tool != .draw, !editing else { return }
                if photoStart.touch != value.startLocation {
                    photoStart.touch = value.startLocation
                    photoStart.offset = page.offset
                }
                let from = photoStart.offset
                model.page.offset = CGSize(width: from.width + value.translation.width / size.width,
                                           height: from.height + value.translation.height / size.width)
            }
            .onEnded { _ in photoStart.touch = nil }
        let pinch = MagnificationGesture()
            .onChanged { value in
                guard tool != .draw, !editing else { return }
                let from = photoStart.scale ?? page.scale
                photoStart.scale = from
                model.page.scale = min(max(from * value, 0.2), 6)
            }
            .onEnded { _ in photoStart.scale = nil }
        let twist = RotationGesture()
            .onChanged { value in
                guard tool != .draw, !editing else { return }
                let from = photoStart.angle ?? page.angle
                photoStart.angle = from
                model.page.angle = from + value.radians
            }
            .onEnded { _ in photoStart.angle = nil }
        return SimultaneousGesture(drag, SimultaneousGesture(pinch, twist))
    }

    private func textGesture(_ item: TextItem, canvas: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                if textStart.touch != value.startLocation {
                    textStart.touch = value.startLocation
                    textStart.pos = item.pos
                }
                let from = textStart.pos
                selected = item.id
                updateText(item.id) {
                    $0.pos = CGPoint(x: min(max(from.x + value.translation.width / canvas.width, 0.02), 0.98),
                                     y: min(max(from.y + value.translation.height / canvas.height, 0.02), 0.98))
                }
            }
            .onEnded { _ in textStart.touch = nil }
        let pinch = MagnificationGesture()
            .onChanged { value in
                let from = textStart.scale ?? item.scale
                textStart.scale = from
                updateText(item.id) { $0.scale = min(max(from * value, 0.25), 5) }
            }
            .onEnded { _ in textStart.scale = nil }
        let twist = RotationGesture()
            .onChanged { value in
                let from = textStart.angle ?? item.angle
                textStart.angle = from
                updateText(item.id) { $0.angle = from + value.radians }
            }
            .onEnded { _ in textStart.angle = nil }
        return SimultaneousGesture(drag, SimultaneousGesture(pinch, twist))
    }

    // MARK: Text helpers

    private var selectedItem: TextItem? {
        guard let id = selected else { return nil }
        return page.texts.first { $0.id == id }
    }

    private func updateText(_ id: UUID, _ change: (inout TextItem) -> Void) {
        var p = page
        guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
        change(&p.texts[i])
        model.page = p
    }

    private func addText(_ text: String = "", font: String = "classic", style: TextStyle = .plain,
                         color: RGBA = .white, scale: CGFloat = 1, edit: Bool = true) {
        var p = page
        let item = TextItem(text: text, font: font, style: style, color: color,
                            pos: CGPoint(x: 0.5, y: edit ? 0.32 : 0.45), scale: scale)
        p.texts.append(item)
        model.page = p
        selected = item.id
        tool = .text
        if edit {
            editing = true
            typing = true
        }
    }

    private func deleteSelected() {
        guard let id = selected else { return }
        var p = page
        p.texts.removeAll { $0.id == id }
        model.page = p
        selected = nil
        editing = false
        typing = false
    }

    private func endEditing() {
        typing = false
        editing = false
        if let item = selectedItem, item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            deleteSelected()
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 10) {
            roundButton("xmark", action: close)
            Spacer(minLength: 0)
            if model.mode == .post && model.hasContent {
                pageStrip
                Button(model.shape.label) {
                    model.shape = model.shape == .portrait ? .square : .portrait
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            if model.mode == .story && page.card?.video != nil {
                chip("Video", on: !still, icon: "play.fill") { still = false }
                chip("Still", on: still, icon: "photo") { still = true }
            }
            Spacer(minLength: 0)
            if tool == .draw {
                Button("Done") { tool = nil }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(height: 40)
            } else if model.hasContent {
                photosMenu
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.pages.indices), id: \.self) { i in
                    Button { selectPage(i) } label: {
                        Text("\(i + 1)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(i == model.index ? Color.black : Color.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(i == model.index ? Color.white : Color.white.opacity(0.14)))
                    }
                    .contextMenu {
                        if model.pages.count > 1 {
                            Button(role: .destructive) { removePage(i) } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
                }
                if model.pages.count < 10 {
                    Button { picker = .add } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                    }
                }
            }
        }
        .frame(maxWidth: 190)
    }

    private func selectPage(_ i: Int) {
        endEditing()
        selected = nil
        model.index = i
    }

    private func removePage(_ i: Int) {
        guard model.pages.count > 1 else { return }
        model.pages.remove(at: i)
        model.index = min(model.index, model.pages.count - 1)
        model.dirty = true
    }

    private var photosMenu: some View {
        Menu {
            Button { picker = .replace } label: { Label("Replace photo", systemImage: "photo") }
            if model.mode == .story && page.card == nil && page.photos.count < 4 {
                Button { picker = .add } label: { Label("Add to collage", systemImage: "square.grid.2x2") }
            }
            if model.mode == .post && model.pages.count < 10 {
                Button { picker = .add } label: { Label("Add pictures", systemImage: "plus.square.on.square") }
            }
        } label: {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 40, height: 40)
        }
    }

    private func roundButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 40, height: 40)
        }
    }

    private var availableTools: [Tool] {
        Tool.allCases.filter { t in
            switch t {
            case .layout: return page.card == nil && page.photos.count > 1
            case .frame: return page.card != nil || page.photos.count == 1
            default: return true
            }
        }
    }

    private var toolBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(availableTools) { t in
                        Button { toggle(t) } label: {
                            Image(systemName: t.icon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(tool == t ? Color.black : Color.white)
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(tool == t ? Color.white : Color.white.opacity(0.1)))
                        }
                        .accessibilityLabel(t.name)
                    }
                }
            }
            Button(action: saveToPhotos) {
                ZStack {
                    if saving {
                        ProgressView().tint(Color.white)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 42, height: 42)
                .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .disabled(sending || saving)
            .accessibilityLabel("Save to Photos")
            Button(action: finish) {
                HStack(spacing: 6) {
                    if sending { ProgressView().tint(Color.black) }
                    Text(model.mode == .story ? "Add to story" : "Next")
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(Color.black)
                .padding(.horizontal, 16)
                .frame(height: 42)
                .background(Capsule().fill(settings.accent.lightColor))
            }
            .disabled(sending || saving)
        }
    }

    private func toggle(_ t: Tool) {
        endEditing()
        if t == .text && tool != .text && page.texts.isEmpty {
            addText()
            return
        }
        tool = tool == t ? nil : t
        if tool != .text { selected = nil }
    }

    // MARK: Trays

    @ViewBuilder
    private var trayArea: some View {
        if let tool = tool, model.hasContent {
            Group {
                switch tool {
                case .background: backgroundTray
                case .text: textTray
                case .filter: filterTray
                case .frame: frameTray
                case .layout: layoutTray
                case .sticker: stickerTray
                case .draw: drawTray
                }
            }
            .frame(maxWidth: .infinity)
            .transition(.opacity)
        }
    }

    private func chip(_ title: String, on: Bool, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(on ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.12)))
        }
    }

    private var backgroundTray: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Backdrop.allCases) { kind in
                        Button { model.page.backdrop = kind } label: {
                            VStack(spacing: 4) {
                                thumb(backdropThumbs[kind], on: page.backdrop == kind)
                                Text(kind.name)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(page.backdrop == kind ? 1 : 0.7))
                            }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                if page.backdrop == .solid {
                    ForEach(swatches, id: \.self) { c in
                        swatch(c, on: page.solid == c) { model.page.solid = c }
                    }
                    ColorPicker("", selection: Binding(get: { page.solid.color },
                                                       set: { model.page.solid = RGBA(UIColor($0)) }),
                                supportsOpacity: false)
                        .labelsHidden()
                }
                if page.backdrop.shuffles {
                    chip("Shuffle", on: false, icon: "shuffle") { model.page.seed += 1 }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 32)
        }
    }

    private func thumb(_ image: UIImage?, on: Bool) -> some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: 44, height: 44 * min(model.ratio, 1.78))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(on ? Color.white : Color.white.opacity(0.15), lineWidth: on ? 2 : 1))
    }

    private var swatches: [RGBA] {
        var list: [RGBA] = [RGBA.white, RGBA.black, RGBA(accent)]
        list += palette.prefix(3).map { RGBA($0) }
        return list
    }

    private func swatch(_ c: RGBA, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(c.color)
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(Color.white.opacity(on ? 1 : 0.3), lineWidth: on ? 2.5 : 1))
        }
    }

    private var filterTray: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                chip("Looks", on: !adjusting) { adjusting = false }
                chip("Adjust", on: adjusting) { adjusting = true }
                Spacer(minLength: 0)
                if adjusting && !page.adjust.isNeutral {
                    chip("Reset", on: false, icon: "arrow.counterclockwise") { model.page.adjust = Adjust() }
                }
            }
            if adjusting {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AdjustKey.allCases) { key in
                            chip(key.name, on: adjustKey == key) { adjustKey = key }
                        }
                    }
                }
                Slider(value: Binding(get: { page.adjust[adjustKey] }, set: { model.page.adjust[adjustKey] = $0 }),
                       in: adjustKey.range)
                    .tint(settings.accent.lightColor)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FilterLook.allCases) { look in
                            Button { model.page.filter = look } label: {
                                VStack(spacing: 4) {
                                    thumbSquare(filterThumbs[look], on: page.filter == look)
                                    Text(look.name)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(page.filter == look ? 1 : 0.7))
                                }
                            }
                        }
                    }
                }
                if page.filter != .none {
                    Slider(value: Binding(get: { page.strength }, set: { model.page.strength = $0 }), in: 0...1)
                        .tint(settings.accent.lightColor)
                }
            }
        }
    }

    private func thumbSquare(_ image: UIImage?, on: Bool) -> some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(on ? Color.white : Color.white.opacity(0.15), lineWidth: on ? 2 : 1))
    }

    private var frameTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if page.card != nil {
                    ForEach(CardStyle.allCases) { style in
                        chip(style.name, on: page.cardStyle == style) { model.page.cardStyle = style }
                    }
                } else {
                    ForEach(PhotoFrame.allCases) { frame in
                        chip(frame.name, on: page.frame == frame) { model.page.frame = frame }
                    }
                }
            }
        }
    }

    private var layoutTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CollageLayout.allCases.filter { $0.fits(page.photos.count) }) { layout in
                    chip(layout.name, on: page.layout == layout, icon: layout.icon) { model.page.layout = layout }
                }
                if page.layout == .scatter {
                    chip("Shuffle", on: false, icon: "shuffle") { model.page.seed += 1 }
                }
            }
        }
    }

    private static let emoji = ["😂", "😍", "🔥", "✨", "💀", "🙏", "❤️", "🥹", "😭", "👀", "💯", "🎉",
                                "⚽️", "🏆", "🎮", "🎧", "📸", "🌙", "☀️", "🌊", "🍜", "☕️", "🚗", "✈️"]

    private var stickerTray: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("Date", on: false, icon: "calendar") {
                        addText(Self.stamp("EEE d MMM").uppercased(), font: "bebas", style: .tape, color: .white, edit: false)
                    }
                    chip("Time", on: false, icon: "clock") {
                        addText(Self.stamp("HH:mm"), font: "mono", style: .glass, color: .white, edit: false)
                    }
                    chip("Location", on: false, icon: "mappin") {
                        addText("\u{1F4CD} ", font: "modern", style: .pill, color: .white)
                    }
                    chip("Label", on: false, icon: "tag") {
                        addText("", font: "typewriter", style: .tape, color: RGBA(UIColor(red: 0.98, green: 0.9, blue: 0.3, alpha: 1)))
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Self.emoji, id: \.self) { e in
                        Button { addText(e, scale: 1.6, edit: false) } label: {
                            Text(e).font(.system(size: 28)).frame(width: 42, height: 42)
                        }
                    }
                }
            }
        }
    }

    private static func stamp(_ format: String) -> String {
        let f = DateFormatter()
        f.dateFormat = format
        return f.string(from: Date())
    }

    private var drawTray: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Ink.allCases) { i in
                    Button { ink = i } label: {
                        Image(systemName: i.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ink == i ? Color.black : Color.white)
                            .frame(width: 38, height: 34)
                            .background(Capsule().fill(ink == i ? Color.white : Color.white.opacity(0.12)))
                    }
                }
                Spacer(minLength: 0)
                Button {
                    var p = page
                    if !p.drawing.strokes.isEmpty { p.drawing.strokes.removeLast() }
                    model.page = p
                } label: {
                    Image(systemName: "arrow.uturn.backward").foregroundStyle(Color.white).frame(width: 34, height: 34)
                }
                Button { model.page.drawing = PKDrawing() } label: {
                    Image(systemName: "trash").foregroundStyle(Color.white).frame(width: 34, height: 34)
                }
            }
            HStack(spacing: 8) {
                ForEach(swatches, id: \.self) { c in
                    swatch(c, on: RGBA(UIColor(inkColor)) == c) { inkColor = c.color }
                }
                ColorPicker("", selection: $inkColor, supportsOpacity: false).labelsHidden()
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Text tray (also shown above the keyboard while typing)

    private var textTray: some View {
        VStack(spacing: 8) {
            if let item = selectedItem {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(FontBook.all) { f in
                            Button { updateText(item.id) { $0.font = f.id } } label: {
                                Text(f.name)
                                    .font(FontBook.swiftUI(f.id, size: 15))
                                    .lineLimit(1)
                                    .foregroundStyle(item.font == f.id ? Color.black : Color.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Capsule().fill(item.font == f.id ? Color.white : Color.white.opacity(0.12)))
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(TextStyle.allCases) { s in
                                chip(s.name, on: item.style == s) { updateText(item.id) { $0.style = s } }
                            }
                        }
                    }
                    Button { updateText(item.id) { $0.align = $0.align.next } } label: {
                        Image(systemName: item.align.icon).foregroundStyle(Color.white).frame(width: 32, height: 32)
                    }
                    Button(action: deleteSelected) {
                        Image(systemName: "trash").foregroundStyle(Color.white).frame(width: 32, height: 32)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(swatches, id: \.self) { c in
                        swatch(c, on: item.color == c) { updateText(item.id) { $0.color = c } }
                    }
                    ColorPicker("", selection: Binding(get: { item.color.color },
                                                       set: { v in updateText(item.id) { $0.color = RGBA(UIColor(v)) } }),
                                supportsOpacity: false)
                        .labelsHidden()
                    Spacer(minLength: 0)
                    if !editing {
                        chip("Edit", on: false, icon: "pencil") {
                            editing = true
                            typing = true
                        }
                    }
                }
            } else {
                HStack {
                    chip("Add text", on: false, icon: "plus") { addText() }
                    Text("Tap text to edit it. Pinch, twist and drag to place it.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.6))
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var textEditor: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("Type something", text: Binding(
                    get: { selectedItem?.text ?? "" },
                    set: { v in if let id = selected { updateText(id) { $0.text = v } } }
                ), axis: .vertical)
                    .focused($typing)
                    .lineLimit(1...4)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.12)))
                Button("Done") { endEditing() }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            textTray
        }
        .padding(12)
        .background(Color.black.opacity(0.92).ignoresSafeArea(edges: .bottom))
    }

    // MARK: Start panel (drafts)

    private var startPanel: some View {
        VStack(spacing: 14) {
            Button { picker = .start } label: {
                Label(model.mode == .story ? "Choose photos" : "Choose pictures", systemImage: "photo.on.rectangle")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 20)
                    .frame(height: 46)
                    .background(Capsule().fill(Color.white))
            }
            if !drafts.isEmpty {
                Text("Drafts")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(drafts) { d in
                            Button { openDraft(d) } label: {
                                Group {
                                    if let t = d.thumb {
                                        Image(uiImage: t).resizable().scaledToFill()
                                    } else {
                                        Color.white.opacity(0.1)
                                    }
                                }
                                .frame(width: 72, height: 72 * min(model.ratio, 1.78))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    DraftStore.delete(d.id)
                                    drafts.removeAll { $0.id == d.id }
                                } label: { Label("Delete draft", systemImage: "trash") }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.06))
    }

    private func openDraft(_ d: DraftInfo) {
        if DraftStore.load(d.id, into: model) {
            showStart = false
        }
    }
}

// MARK: - Drawing

struct InkCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var tool: PKTool
    var active: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.drawingPolicy = .anyInput
        view.isScrollEnabled = false
        view.drawing = drawing
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if view.drawing.strokes.count != drawing.strokes.count {
            context.coordinator.syncing = true
            view.drawing = drawing
            context.coordinator.syncing = false
        }
        view.tool = tool
        view.isUserInteractionEnabled = active
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: InkCanvas
        var syncing = false

        init(_ parent: InkCanvas) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !syncing else { return }
            let drawing = canvasView.drawing
            DispatchQueue.main.async { self.parent.drawing = drawing }
        }
    }
}

// MARK: - Photo picker

/// The system photo picker (it runs outside Lumen, so no library access is needed).
struct PhotoPicker: UIViewControllerRepresentable {
    let limit: Int
    let onPick: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = max(1, limit)
        config.selection = .ordered
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([UIImage]) -> Void

        init(onPick: @escaping ([UIImage]) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                onPick([])
                return
            }
            var images = [UIImage?](repeating: nil, count: results.count)
            let group = DispatchGroup()
            let lock = NSLock()
            for (i, result) in results.enumerated() {
                let provider = result.itemProvider
                guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
                group.enter()
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    // Shrink here, off the main thread, so ten big photos don't freeze the app.
                    let ready = (object as? UIImage).map { Renderer.prepared($0, longSide: 2160) }
                    lock.lock()
                    images[i] = ready
                    lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: .main) { self.onPick(images.compactMap { $0 }) }
        }
    }
}
