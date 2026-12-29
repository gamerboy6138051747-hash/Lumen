import SwiftUI
import UIKit
import PencilKit

// MARK: - What the composer makes

enum ComposerMode: String, Codable {
    case story, post
}

/// Feed posts: tall (4:5) or square.
enum PostShape: String, Codable, CaseIterable {
    case portrait, square

    /// Height over width.
    var ratio: CGFloat { self == .portrait ? 1350.0 / 1080.0 : 1 }
    var label: String { self == .portrait ? "4:5" : "1:1" }
}

/// A post or reel you found, placed on your story as a card.
struct PostCard {
    let id = UUID()
    var image: UIImage
    var preview: UIImage
    var avatar: UIImage?
    var handle: String
    var caption: String
    var isReel: Bool
    /// The post's own video, when it has one.
    var video: URL?

    init(image: UIImage, avatar: UIImage?, handle: String, caption: String, isReel: Bool, video: URL? = nil) {
        let upright = Renderer.prepared(image, longSide: 2160)
        self.image = upright
        self.preview = Renderer.prepared(upright, longSide: 1100)
        self.avatar = avatar
        self.handle = handle
        self.caption = caption
        self.isReel = isReel
        self.video = video
    }
}

/// What opened the composer.
struct ComposerRequest: Identifiable {
    let id = UUID()
    var mode: ComposerMode
    var card: PostCard?
}

/// The finished pictures, in order.
struct ComposerOutput {
    var mode: ComposerMode
    var images: [UIImage]
    /// A finished story video (a file on this phone), instead of pictures.
    var video: URL?
}

struct Photo: Identifiable {
    let id: UUID
    var image: UIImage
    var preview: UIImage

    init(_ image: UIImage, id: UUID = UUID()) {
        let upright = Renderer.prepared(image, longSide: 2160)
        self.id = id
        self.image = upright
        self.preview = Renderer.prepared(upright, longSide: 1100)
    }
}

// MARK: - Choices

enum Backdrop: String, Codable, CaseIterable, Identifiable {
    case blur, palette, mesh, duotone, film, paper, grid, dots, override, solid

    var id: String { rawValue }
    var name: String {
        switch self {
        case .blur: return "Blur"
        case .palette: return "Colours"
        case .mesh: return "Mesh"
        case .duotone: return "Duotone"
        case .film: return "Film"
        case .paper: return "Paper"
        case .grid: return "Grid"
        case .dots: return "Dots"
        case .override: return "Override"
        case .solid: return "Solid"
        }
    }

    /// Backgrounds that can be reshuffled.
    var shuffles: Bool { self == .mesh || self == .palette || self == .film }
}

enum PhotoFrame: String, Codable, CaseIterable, Identifiable {
    case plain, rounded, polaroid, outline

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
}

enum CardStyle: String, Codable, CaseIterable, Identifiable {
    case header, caption, clean, polaroid, dark

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
}

enum CollageLayout: String, Codable, CaseIterable, Identifiable {
    case row, column, feature, grid, scatter

    var id: String { rawValue }
    var name: String {
        switch self {
        case .row: return "Side by side"
        case .column: return "Stacked"
        case .feature: return "Feature"
        case .grid: return "Grid"
        case .scatter: return "Scatter"
        }
    }
    var icon: String {
        switch self {
        case .row: return "rectangle.split.2x1"
        case .column: return "rectangle.split.1x2"
        case .feature: return "rectangle.split.3x1"
        case .grid: return "square.grid.2x2"
        case .scatter: return "photo.stack"
        }
    }

    func fits(_ count: Int) -> Bool {
        switch self {
        case .row, .column: return count == 2
        case .feature: return count == 3
        case .grid: return count >= 3
        case .scatter: return count >= 2
        }
    }

    static func preferred(for count: Int) -> CollageLayout {
        switch count {
        case 2: return .row
        case 3: return .feature
        default: return .grid
        }
    }
}

enum FilterLook: String, Codable, CaseIterable, Identifiable {
    case none, warm, cool, faded, golden, mono, noir, vhs, override

    var id: String { rawValue }
    var name: String {
        switch self {
        case .none: return "Original"
        case .warm: return "Warm film"
        case .cool: return "Cool film"
        case .faded: return "Faded"
        case .golden: return "Golden"
        case .mono: return "Mono"
        case .noir: return "Noir"
        case .vhs: return "VHS"
        case .override: return "Override"
        }
    }
}

struct Adjust: Codable, Equatable, Hashable {
    var brightness: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0
    var warmth: Double = 0
    var grain: Double = 0
    var vignette: Double = 0

    var isNeutral: Bool { self == Adjust() }
}

enum AdjustKey: String, CaseIterable, Identifiable {
    case brightness, contrast, saturation, warmth, grain, vignette

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    /// Grain and vignette only go up.
    var range: ClosedRange<Double> { (self == .grain || self == .vignette) ? 0...1 : -1...1 }
}

extension Adjust {
    subscript(key: AdjustKey) -> Double {
        get {
            switch key {
            case .brightness: return brightness
            case .contrast: return contrast
            case .saturation: return saturation
            case .warmth: return warmth
            case .grain: return grain
            case .vignette: return vignette
            }
        }
        set {
            switch key {
            case .brightness: brightness = newValue
            case .contrast: contrast = newValue
            case .saturation: saturation = newValue
            case .warmth: warmth = newValue
            case .grain: grain = newValue
            case .vignette: vignette = newValue
            }
        }
    }
}

enum TextStyle: String, Codable, CaseIterable, Identifiable {
    case plain, pill, glass, outline, neon, tape

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
}

enum TextAlign: String, Codable, CaseIterable {
    case left, center, right

    var icon: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }
    var next: TextAlign {
        switch self {
        case .left: return .center
        case .center: return .right
        case .right: return .left
        }
    }
}

struct RGBA: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var w: CGFloat = 0
            color.getWhite(&w, alpha: &a)
            r = w
            g = w
            b = w
        }
        self.r = Double(r)
        self.g = Double(g)
        self.b = Double(b)
        self.a = Double(a)
    }

    var ui: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    var color: Color { Color(ui) }
    var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }

    static let white = RGBA(.white)
    static let black = RGBA(.black)
}

/// Words and stickers on the picture.
struct TextItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var font: String
    var style: TextStyle = .plain
    var color: RGBA = .white
    var align: TextAlign = .center
    /// Centre, as a fraction of the canvas.
    var pos = CGPoint(x: 0.5, y: 0.5)
    var scale: CGFloat = 1
    var angle: Double = 0

    var look: TextLook { TextLook(text: text, font: font, style: style, color: color, align: align) }
}

/// Everything that changes how a text item is drawn (not where).
struct TextLook: Hashable {
    var text: String
    var font: String
    var style: TextStyle
    var color: RGBA
    var align: TextAlign
}

// MARK: - A page (one story, or one picture of a post)

struct ComposerPage: Identifiable {
    var id = UUID()
    var photos: [Photo] = []
    var card: PostCard?
    var cardStyle: CardStyle = .header
    var layout: CollageLayout = .grid
    var frame: PhotoFrame = .plain
    var filter: FilterLook = .none
    var strength: Double = 1
    var adjust = Adjust()
    var backdrop: Backdrop = .blur
    var solid: RGBA = .black
    var seed = 0
    var scale: CGFloat = 1
    /// Fraction of the canvas width.
    var offset: CGSize = .zero
    var angle: Double = 0
    var texts: [TextItem] = []
    var drawing = PKDrawing()
    /// The size (in points) the drawing was made at.
    var drawSize: CGSize = .zero

    var isEmpty: Bool { photos.isEmpty && card == nil }

    /// The picture the backgrounds are made from.
    var basePreview: UIImage? { card?.preview ?? photos.first?.preview }
    var baseImage: UIImage? { card?.image ?? photos.first?.image }

    var subjectKey: SubjectKey {
        SubjectKey(photos: photos.map { $0.id }, card: card?.id, cardStyle: cardStyle, layout: layout,
                   frame: frame, filter: filter, strength: strength, adjust: adjust)
    }

    var backdropKey: BackdropKey {
        BackdropKey(base: card?.id ?? photos.first?.id, backdrop: backdrop, solid: solid, seed: seed)
    }
}

struct SubjectKey: Hashable {
    var photos: [UUID]
    var card: UUID?
    var cardStyle: CardStyle
    var layout: CollageLayout
    var frame: PhotoFrame
    var filter: FilterLook
    var strength: Double
    var adjust: Adjust
}

struct BackdropKey: Hashable {
    var base: UUID?
    var backdrop: Backdrop
    var solid: RGBA
    var seed: Int
}

// MARK: - The composer's state

final class ComposerModel: ObservableObject {
    @Published var mode: ComposerMode
    @Published var shape: PostShape = .portrait
    @Published var pages: [ComposerPage] = [ComposerPage()]
    @Published var index = 0
    var draftID: String?
    /// Something has been changed since opening (or loading a draft).
    @Published var dirty = false

    init(mode: ComposerMode) {
        self.mode = mode
    }

    var page: ComposerPage {
        get { pages[min(index, pages.count - 1)] }
        set {
            pages[min(index, pages.count - 1)] = newValue
            dirty = true
        }
    }

    /// Canvas height over width.
    var ratio: CGFloat { mode == .story ? 16.0 / 9.0 : shape.ratio }
    var pixelSize: CGSize { CGSize(width: 1080, height: (1080 * ratio).rounded()) }
    var maxPhotos: Int { mode == .story ? 4 : 10 }
    var hasContent: Bool { pages.contains { !$0.isEmpty } }

    /// New photos: a story makes a collage of them, a post makes one page each.
    func add(_ images: [UIImage], replacing: Bool) {
        guard !images.isEmpty else { return }
        let photos = images.map { Photo($0) }
        if mode == .post {
            if replacing, pages.count == 1, pages[0].isEmpty {
                pages = photos.map { photo in ComposerPage(photos: [photo]) }
            } else if replacing {
                var current = page
                current.photos = [photos[0]]
                current.card = nil
                page = current
                let extra = photos.dropFirst().map { ComposerPage(photos: [$0]) }
                pages.insert(contentsOf: extra, at: index + 1)
            } else {
                let room = max(0, 10 - pages.count)
                pages.append(contentsOf: photos.prefix(room).map { ComposerPage(photos: [$0]) })
            }
        } else {
            var current = page
            if replacing {
                current.photos = Array(photos.prefix(4))
                current.card = nil
            } else {
                current.photos = Array((current.photos + photos).prefix(4))
            }
            if current.photos.count > 1 { current.layout = CollageLayout.preferred(for: current.photos.count) }
            current.scale = 1
            current.offset = .zero
            current.angle = 0
            page = current
        }
        dirty = true
    }
}

// MARK: - Drafts

struct DraftInfo: Identifiable {
    let id: String
    let date: Date
    let mode: ComposerMode
    let thumb: UIImage?
}

/// Drafts live in the app's own folder; nothing leaves the phone.
enum DraftStore {
    private struct CardFile: Codable {
        var image: String
        var avatar: String?
        var handle: String
        var caption: String
        var isReel: Bool
        var video: URL?
    }

    private struct PageFile: Codable {
        var photos: [String]
        var card: CardFile?
        var cardStyle: CardStyle
        var layout: CollageLayout
        var frame: PhotoFrame
        var filter: FilterLook
        var strength: Double
        var adjust: Adjust
        var backdrop: Backdrop
        var solid: RGBA
        var seed: Int
        var scale: CGFloat
        var offset: CGSize
        var angle: Double
        var texts: [TextItem]
        var drawing: Data
        var drawSize: CGSize
    }

    private struct DraftFile: Codable {
        var mode: ComposerMode
        var shape: PostShape
        var date: Date
        var pages: [PageFile]
    }

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Drafts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func list() -> [DraftInfo] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let infos: [DraftInfo] = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("draft.json")),
                  let file = try? JSONDecoder().decode(DraftFile.self, from: data) else { return nil }
            let thumb = UIImage(contentsOfFile: dir.appendingPathComponent("thumb.jpg").path)
            return DraftInfo(id: dir.lastPathComponent, date: file.date, mode: file.mode, thumb: thumb)
        }
        return infos.sorted { $0.date > $1.date }
    }

    @discardableResult
    static func save(_ model: ComposerModel, thumb: UIImage?) -> String {
        let id = model.draftID ?? UUID().uuidString
        let dir = folder.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func write(_ image: UIImage?, _ name: String) -> String? {
            guard let image = image, let data = image.jpegData(compressionQuality: 0.92) else { return nil }
            try? data.write(to: dir.appendingPathComponent(name))
            return name
        }

        var pages: [PageFile] = []
        for (p, page) in model.pages.enumerated() {
            let photos = page.photos.enumerated().compactMap { i, photo in write(photo.image, "p\(p)-\(i).jpg") }
            var card: CardFile?
            if let c = page.card, let image = write(c.image, "p\(p)-card.jpg") {
                card = CardFile(image: image, avatar: write(c.avatar, "p\(p)-avatar.jpg"),
                                handle: c.handle, caption: c.caption, isReel: c.isReel, video: c.video)
            }
            pages.append(PageFile(photos: photos, card: card, cardStyle: page.cardStyle, layout: page.layout,
                                  frame: page.frame, filter: page.filter, strength: page.strength,
                                  adjust: page.adjust, backdrop: page.backdrop, solid: page.solid, seed: page.seed,
                                  scale: page.scale, offset: page.offset, angle: page.angle, texts: page.texts,
                                  drawing: page.drawing.dataRepresentation(), drawSize: page.drawSize))
        }
        let file = DraftFile(mode: model.mode, shape: model.shape, date: Date(), pages: pages)
        if let data = try? JSONEncoder().encode(file) {
            try? data.write(to: dir.appendingPathComponent("draft.json"))
        }
        _ = write(thumb, "thumb.jpg")
        model.draftID = id
        model.dirty = false
        return id
    }

    static func load(_ id: String, into model: ComposerModel) -> Bool {
        let dir = folder.appendingPathComponent(id, isDirectory: true)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("draft.json")),
              let file = try? JSONDecoder().decode(DraftFile.self, from: data) else { return false }
        func image(_ name: String?) -> UIImage? {
            // Read fully into memory: saving a draft again replaces these files.
            guard let name = name,
                  let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
            return UIImage(data: data)
        }
        var pages: [ComposerPage] = []
        for f in file.pages {
            var page = ComposerPage()
            page.photos = f.photos.compactMap { image($0) }.map { Photo($0) }
            if let c = f.card, let img = image(c.image) {
                page.card = PostCard(image: img, avatar: image(c.avatar), handle: c.handle,
                                     caption: c.caption, isReel: c.isReel, video: c.video)
            }
            page.cardStyle = f.cardStyle
            page.layout = f.layout
            page.frame = f.frame
            page.filter = f.filter
            page.strength = f.strength
            page.adjust = f.adjust
            page.backdrop = f.backdrop
            page.solid = f.solid
            page.seed = f.seed
            page.scale = f.scale
            page.offset = f.offset
            page.angle = f.angle
            page.texts = f.texts
            page.drawing = (try? PKDrawing(data: f.drawing)) ?? PKDrawing()
            page.drawSize = f.drawSize
            if !page.isEmpty { pages.append(page) }
        }
        guard !pages.isEmpty else { return false }
        model.mode = file.mode
        model.shape = file.shape
        model.pages = pages
        model.index = 0
        model.draftID = id
        model.dirty = false
        return true
    }

    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id, isDirectory: true))
    }
}
