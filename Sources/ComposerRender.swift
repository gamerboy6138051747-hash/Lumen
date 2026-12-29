import SwiftUI
import UIKit
import CoreText
import CoreImage
import PencilKit

// MARK: - Fonts

struct StoryFont: Identifiable {
    enum Source {
        case system(UIFont.Weight, UIFontDescriptor.SystemDesign)
        case named(String)
        case file(String, weight: CGFloat?)
    }

    let id: String
    let name: String
    let source: Source
    /// Some faces look small at the same point size.
    var scale: CGFloat = 1
}

/// Story fonts: a few system faces plus free (OFL / Apache) fonts that the
/// build downloads into the app. Nothing is fetched at run time.
enum FontBook {
    static let all: [StoryFont] = [
        StoryFont(id: "classic", name: "Classic", source: .system(.bold, .rounded)),
        StoryFont(id: "modern", name: "Modern", source: .system(.heavy, .default)),
        StoryFont(id: "serif", name: "Serif", source: .system(.bold, .serif)),
        StoryFont(id: "playfair", name: "Playfair", source: .file("PlayfairDisplay-VF", weight: 700)),
        StoryFont(id: "instrument", name: "Instrument", source: .file("InstrumentSerif-Regular", weight: nil), scale: 1.15),
        StoryFont(id: "instrumentItalic", name: "Italic", source: .file("InstrumentSerif-Italic", weight: nil), scale: 1.15),
        StoryFont(id: "dmserif", name: "DM Serif", source: .file("DMSerifDisplay-Regular", weight: nil)),
        StoryFont(id: "anton", name: "Anton", source: .file("Anton-Regular", weight: nil), scale: 1.1),
        StoryFont(id: "bebas", name: "Bebas", source: .file("BebasNeue-Regular", weight: nil), scale: 1.3),
        StoryFont(id: "archivo", name: "Archivo", source: .file("ArchivoBlack-Regular", weight: nil)),
        StoryFont(id: "grotesk", name: "Grotesk", source: .file("SpaceGrotesk-VF", weight: 700)),
        StoryFont(id: "syne", name: "Syne", source: .file("Syne-VF", weight: 800)),
        StoryFont(id: "rajdhani", name: "Rajdhani", source: .named("Rajdhani-Bold"), scale: 1.2),
        StoryFont(id: "mono", name: "Mono", source: .file("JetBrainsMono-VF", weight: 700), scale: 0.9),
        StoryFont(id: "typewriter", name: "Typewriter", source: .file("SpecialElite-Regular", weight: nil)),
        StoryFont(id: "caveat", name: "Caveat", source: .file("Caveat-VF", weight: 700), scale: 1.35),
        StoryFont(id: "marker", name: "Marker", source: .file("PermanentMarker-Regular", weight: nil)),
        StoryFont(id: "pacifico", name: "Pacifico", source: .file("Pacifico-Regular", weight: nil)),
    ]

    private static var postScript: [String: String] = [:]
    private static var registered = false
    private static let lock = NSLock()

    static func font(_ id: String) -> StoryFont { all.first { $0.id == id } ?? all[0] }

    /// Registers the bundled font files once (process only).
    static func register() {
        lock.lock()
        defer { lock.unlock() }
        guard !registered else { return }
        registered = true
        for font in all {
            guard case let .file(file, _) = font.source,
                  let url = Bundle.main.url(forResource: file, withExtension: "ttf"),
                  let provider = CGDataProvider(url: url as CFURL),
                  let cg = CGFont(provider),
                  let name = cg.postScriptName as String? else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            postScript[file] = name
        }
    }

    static func uiFont(_ id: String, size: CGFloat) -> UIFont {
        register()
        let font = self.font(id)
        let size = size * font.scale
        switch font.source {
        case let .system(weight, design):
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
            return UIFont(descriptor: descriptor, size: size)
        case let .named(name):
            return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: .bold)
        case let .file(file, weight):
            guard let name = postScript[file] else { return .systemFont(ofSize: size, weight: .bold) }
            var attributes: [UIFontDescriptor.AttributeName: Any] = [.name: name]
            if let weight = weight {
                let key = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
                attributes[key] = [NSNumber(value: 0x7767_6874): NSNumber(value: Double(weight))]
            }
            return UIFont(descriptor: UIFontDescriptor(fontAttributes: attributes), size: size)
        }
    }

    static func swiftUI(_ id: String, size: CGFloat) -> Font {
        Font(uiFont(id, size: size) as CTFont)
    }
}

// MARK: - Drawing helpers

enum Renderer {
    static let ci = CIContext(options: [.cacheIntermediates: false])

    static func format(opaque: Bool = false) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .standard
        return format
    }

    /// Upright, and at most longSide pixels on its long side.
    static func prepared(_ image: UIImage, longSide: CGFloat) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let long = max(pixels.width, pixels.height)
        let ratio = long > longSide ? longSide / long : 1
        if ratio == 1 && image.imageOrientation == .up && image.scale == 1 { return image }
        let target = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        return UIGraphicsImageRenderer(size: target, format: format()).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func fit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        let ratio = min(box.width / image.width, box.height / image.height)
        return CGSize(width: image.width * ratio, height: image.height * ratio)
    }

    static func drawFilling(_ image: UIImage, in rect: CGRect) {
        let ratio = max(rect.width / image.size.width, rect.height / image.size.height)
        let w = image.size.width * ratio
        let h = image.size.height * ratio
        image.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
    }

    static func cgImage(_ image: CIImage, extent: CGRect) -> UIImage? {
        guard let cg = ci.createCGImage(image, from: extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func blurred(_ image: UIImage, radius: CGFloat, longSide: CGFloat = 360) -> UIImage? {
        let small = prepared(image, longSide: longSide)
        guard let input = CIImage(image: small) else { return nil }
        let output = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: input.extent)
        return cgImage(output, extent: input.extent)
    }

    /// A few strong colours from the picture, brightest first, darkest last.
    static func palette(_ image: UIImage?) -> [UIColor] {
        let fallback: [UIColor] = [UIColor(red: 0.95, green: 0.55, blue: 0.35, alpha: 1),
                                   UIColor(red: 0.55, green: 0.35, blue: 0.85, alpha: 1),
                                   UIColor(red: 0.9, green: 0.3, blue: 0.5, alpha: 1),
                                   UIColor(red: 0.08, green: 0.07, blue: 0.12, alpha: 1)]
        guard let image = image, let cg = prepared(image, longSide: 24).cgImage else { return fallback }
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var bins = [(weight: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)](repeating: (0, 0, 0, 0), count: 12)
        var dark = (n: CGFloat(0), r: CGFloat(0), g: CGFloat(0), b: CGFloat(0))
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = CGFloat(pixels[i]) / 255, g = CGFloat(pixels[i + 1]) / 255, b = CGFloat(pixels[i + 2]) / 255
            let color = UIColor(red: r, green: g, blue: b, alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
            if bri < 0.35 {
                dark.n += 1
                dark.r += r
                dark.g += g
                dark.b += b
            }
            let weight = sat * (0.25 + bri)
            let bin = min(11, Int(hue * 12))
            bins[bin].weight += weight
            bins[bin].r += r * weight
            bins[bin].g += g * weight
            bins[bin].b += b * weight
        }
        let strong = bins.filter { $0.weight > 0.4 }.sorted { $0.weight > $1.weight }.prefix(3).map { bin -> UIColor in
            let c = UIColor(red: bin.r / bin.weight, green: bin.g / bin.weight, blue: bin.b / bin.weight, alpha: 1)
            return vivid(c)
        }
        var colors = Array(strong)
        if colors.isEmpty { colors = [fallback[0], fallback[1]] }
        if colors.count == 1 { colors.append(shift(colors[0], hue: 0.12)) }
        if colors.count == 2 { colors.append(shift(colors[0], hue: -0.1)) }
        let deep = dark.n > 0
            ? UIColor(red: dark.r / dark.n * 0.6, green: dark.g / dark.n * 0.6, blue: dark.b / dark.n * 0.6, alpha: 1)
            : UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1)
        return colors + [deep]
    }

    static func vivid(_ color: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(1, max(0.35, s * 1.15)), brightness: min(1, max(0.45, b * 1.1)), alpha: 1)
    }

    static func shift(_ color: UIColor, hue delta: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var nh = h + delta
        if nh < 0 { nh += 1 }
        if nh > 1 { nh -= 1 }
        return UIColor(hue: nh, saturation: s, brightness: b, alpha: 1)
    }

    /// Deterministic random numbers, so a background looks the same in the
    /// preview and in the finished story.
    struct Seeded {
        var state: UInt64
        init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed &* 2_654_435_761 &+ 0x9E37_79B9) | 1 }
        mutating func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 10_000) / 10_000
        }
    }
}

// MARK: - Filters

enum Filters {
    static func apply(_ image: UIImage, look: FilterLook, strength: Double, adjust: Adjust, accent: UIColor) -> UIImage {
        guard look != .none || !adjust.isNeutral, let input = CIImage(image: image) else { return image }
        let out = process(input, look: look, strength: strength, adjust: adjust, accent: accent)
        return Renderer.cgImage(out, extent: input.extent) ?? image
    }

    /// The same look on any picture or video frame.
    static func process(_ input: CIImage, look: FilterLook, strength: Double, adjust: Adjust, accent: UIColor) -> CIImage {
        let extent = input.extent
        var out = input
        if look != .none {
            let styled = self.look(look, input, accent: accent).cropped(to: extent)
            out = strength >= 0.999 ? styled : input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: styled, kCIInputTimeKey: strength,
            ])
        }
        return adjusted(out, adjust, extent: extent).cropped(to: extent)
    }

    private static func gains(_ image: CIImage, r: CGFloat, g: CGFloat, b: CGFloat, lift: CGFloat = 0) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0),
        ])
    }

    private static func controls(_ image: CIImage, brightness: Double = 0, contrast: Double = 1, saturation: Double = 1) -> CIImage {
        image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation,
        ])
    }

    static func grain(_ image: CIImage, amount: Double) -> CIImage {
        guard amount > 0.01, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let speck = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount * 0.35)),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ]).cropped(to: image.extent)
        return speck.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    private static func look(_ look: FilterLook, _ input: CIImage, accent: UIColor) -> CIImage {
        switch look {
        case .none:
            return input
        case .warm:
            let warm = gains(input, r: 1.08, g: 1.0, b: 0.86, lift: 0.03)
            return grain(controls(warm, contrast: 1.04, saturation: 1.06), amount: 0.25)
        case .cool:
            let cool = gains(input, r: 0.9, g: 1.0, b: 1.1, lift: 0.02)
            return grain(controls(cool, contrast: 1.06, saturation: 0.9), amount: 0.2)
        case .faded:
            return input.applyingFilter("CIPhotoEffectFade")
        case .golden:
            let gold = gains(input, r: 1.12, g: 1.04, b: 0.8)
            return controls(gold, brightness: 0.02, contrast: 1.06, saturation: 1.15)
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.6, kCIInputRadiusKey: 1.6])
        case .mono:
            return input.applyingFilter("CIPhotoEffectMono")
        case .noir:
            return grain(input.applyingFilter("CIPhotoEffectNoir"), amount: 0.3)
        case .vhs:
            let extent = input.extent
            let shift = max(2, extent.width / 360)
            let red = gains(input, r: 1, g: 0, b: 0).transformed(by: CGAffineTransform(translationX: shift, y: 0))
            let rest = gains(input, r: 0, g: 1, b: 1)
            let split = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: rest])
                .cropped(to: extent)
            let soft = controls(split, contrast: 1.08, saturation: 1.25)
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: shift * 0.35]).cropped(to: extent)
            let lines = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.22),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
                "inputWidth": max(1.5, extent.height / 400),
            ])?.outputImage?.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: extent)
            let lined = lines.map { $0.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: soft]) } ?? soft
            return grain(lined, amount: 0.3)
        case .override:
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            accent.getRed(&r, green: &g, blue: &b, alpha: &a)
            let duo = input.applyingFilter("CIPhotoEffectMono").applyingFilter("CIFalseColor", parameters: [
                "inputColor0": CIColor(red: 0.02, green: 0.04, blue: 0.06),
                "inputColor1": CIColor(red: min(1, r * 1.25 + 0.1), green: min(1, g * 1.25 + 0.1), blue: min(1, b * 1.25 + 0.1)),
            ])
            let mixed = input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: duo, kCIInputTimeKey: 0.75,
            ])
            return controls(mixed, contrast: 1.12)
        }
    }

    private static func adjusted(_ image: CIImage, _ adjust: Adjust, extent: CGRect) -> CIImage {
        guard !adjust.isNeutral else { return image }
        var out = image
        if adjust.brightness != 0 || adjust.contrast != 0 || adjust.saturation != 0 {
            out = controls(out, brightness: adjust.brightness * 0.22, contrast: 1 + adjust.contrast * 0.35,
                           saturation: 1 + adjust.saturation)
        }
        if adjust.warmth != 0 {
            let w = CGFloat(adjust.warmth)
            out = gains(out, r: 1 + w * 0.1, g: 1 + w * 0.02, b: 1 - w * 0.14)
        }
        if adjust.vignette > 0 {
            out = out.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: adjust.vignette * 1.6,
                                                                 kCIInputRadiusKey: 1.4])
        }
        out = grain(out.cropped(to: extent), amount: adjust.grain)
        return out
    }
}

// MARK: - Backgrounds

enum Backdrops {
    static func render(_ kind: Backdrop, size: CGSize, base: UIImage?, palette: [UIColor], solid: UIColor,
                       seed: Int, accent: UIColor) -> UIImage {
        let rect = CGRect(origin: .zero, size: size)
        let unit = size.width / 1080
        var random = Renderer.Seeded(seed + 7)
        let colors = palette.count >= 4 ? palette : Renderer.palette(nil)

        let image = UIGraphicsImageRenderer(size: size, format: Renderer.format(opaque: true)).image { ctx in
            let cg = ctx.cgContext
            UIColor.black.setFill()
            cg.fill(rect)
            switch kind {
            case .blur:
                if let base = base, let soft = Renderer.blurred(base, radius: 18) {
                    Renderer.drawFilling(soft, in: rect)
                    UIColor.black.withAlphaComponent(0.25).setFill()
                    cg.fill(rect)
                }
            case .palette:
                let order = seed % 3
                let a = colors[order % 3], b = colors[(order + 1) % 3], c = colors[3]
                let angle = random.next() * .pi
                let dx = cos(angle) * size.height / 2, dy = sin(angle) * size.height / 2
                gradient(cg, [a, b, c], from: CGPoint(x: size.width / 2 - dx, y: size.height / 2 - dy),
                         to: CGPoint(x: size.width / 2 + dx, y: size.height / 2 + dy))
            case .mesh:
                // Blobs of the photo's colours, drawn small and softened.
                // Always at the same small size, so the preview matches the result.
                let small = CGSize(width: 120, height: (120 * size.height / max(1, size.width)).rounded())
                let blobs = UIGraphicsImageRenderer(size: small, format: Renderer.format(opaque: true)).image { s in
                    colors[3].setFill()
                    s.cgContext.fill(CGRect(origin: .zero, size: small))
                    for i in 0..<6 {
                        let color = colors[i % 3]
                        let center = CGPoint(x: random.next() * small.width, y: random.next() * small.height)
                        let radius = (0.35 + random.next() * 0.45) * small.width
                        radial(s.cgContext, color, alpha: 0.95, center: center, radius: radius)
                    }
                }
                if let soft = Renderer.blurred(blobs, radius: 9, longSide: max(small.width, small.height)) {
                    soft.draw(in: rect)
                } else {
                    blobs.draw(in: rect)
                }
            case .duotone:
                if let base = base, let input = CIImage(image: Renderer.prepared(base, longSide: 900)) {
                    let light = colors[0], deep = colors[3]
                    let duo = input.applyingFilter("CIPhotoEffectMono").applyingFilter("CIFalseColor", parameters: [
                        "inputColor0": CIColor(color: deep),
                        "inputColor1": CIColor(color: light),
                    ]).applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 3]).cropped(to: input.extent)
                    if let out = Renderer.cgImage(duo, extent: input.extent) { Renderer.drawFilling(out, in: rect) }
                } else {
                    gradient(cg, [colors[0], colors[3]], from: .zero, to: CGPoint(x: 0, y: size.height))
                }
            case .film:
                UIColor(red: 0.07, green: 0.065, blue: 0.06, alpha: 1).setFill()
                cg.fill(rect)
                let corner = CGPoint(x: random.next() > 0.5 ? size.width : 0, y: random.next() * size.height * 0.4)
                radial(cg, UIColor(red: 1, green: 0.45, blue: 0.15, alpha: 1), alpha: 0.55, center: corner, radius: size.width * 0.9)
                radial(cg, UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 1), alpha: 0.25, center: corner, radius: size.width * 0.35)
            case .paper:
                UIColor(red: 0.94, green: 0.91, blue: 0.86, alpha: 1).setFill()
                cg.fill(rect)
            case .grid:
                UIColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1).setFill()
                cg.fill(rect)
                UIColor(white: 0, alpha: 0.09).setStroke()
                cg.setLineWidth(max(1, 2 * unit))
                let step = 54 * unit
                var x: CGFloat = 0
                while x <= size.width {
                    cg.move(to: CGPoint(x: x, y: 0))
                    cg.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = 0
                while y <= size.height {
                    cg.move(to: CGPoint(x: 0, y: y))
                    cg.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                cg.strokePath()
            case .dots:
                UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1).setFill()
                cg.fill(rect)
                UIColor(white: 1, alpha: 0.16).setFill()
                let step = 40 * unit, r = 3.2 * unit
                var y: CGFloat = step / 2
                while y < size.height {
                    var x: CGFloat = step / 2
                    while x < size.width {
                        cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                        x += step
                    }
                    y += step
                }
            case .override:
                UIColor(red: 0.047, green: 0.055, blue: 0.063, alpha: 1).setFill()
                cg.fill(rect)
                radial(cg, accent, alpha: 0.4, center: CGPoint(x: size.width / 2, y: size.height * 0.92), radius: size.width * 0.9)
                UIColor(white: 0, alpha: 0.28).setFill()
                var y: CGFloat = 0
                let line = max(2, 4 * unit)
                while y < size.height {
                    cg.fill(CGRect(x: 0, y: y, width: size.width, height: line / 2))
                    y += line
                }
                accent.withAlphaComponent(0.8).setStroke()
                cg.setLineWidth(max(2, 4 * unit))
                let m = 44 * unit, l = 70 * unit
                for corner in [CGPoint(x: m, y: m), CGPoint(x: size.width - m, y: m),
                               CGPoint(x: m, y: size.height - m), CGPoint(x: size.width - m, y: size.height - m)] {
                    let sx: CGFloat = corner.x < size.width / 2 ? 1 : -1
                    let sy: CGFloat = corner.y < size.height / 2 ? 1 : -1
                    cg.move(to: CGPoint(x: corner.x, y: corner.y + l * sy))
                    cg.addLine(to: corner)
                    cg.addLine(to: CGPoint(x: corner.x + l * sx, y: corner.y))
                }
                cg.strokePath()
            case .solid:
                solid.setFill()
                cg.fill(rect)
            }
        }

        // Film and paper get a fine grain.
        guard kind == .film || kind == .paper, let input = CIImage(image: image) else { return image }
        let grained = Filters.grain(input, amount: kind == .film ? 0.55 : 0.35).cropped(to: input.extent)
        return Renderer.cgImage(grained, extent: input.extent) ?? image
    }

    private static func gradient(_ cg: CGContext, _ colors: [UIColor], from: CGPoint, to: CGPoint) {
        let cgColors = colors.map { $0.cgColor } as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: nil) else { return }
        cg.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func radial(_ cg: CGContext, _ color: UIColor, alpha: CGFloat, center: CGPoint, radius: CGFloat) {
        let colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        cg.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
}

// MARK: - Text

/// Text is drawn into a picture at story size (1080 wide), and that same
/// picture is shown in the editor, so what you see is what gets posted.
enum TextArt {
    static let baseSize: CGFloat = 78
    static let maxWidth: CGFloat = 900
    private static var cache: [TextLook: UIImage] = [:]
    private static let lock = NSLock()

    static func image(_ look: TextLook) -> UIImage {
        lock.lock()
        if let hit = cache[look] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let made = draw(look)
        lock.lock()
        if cache.count > 80 { cache.removeAll() }
        cache[look] = made
        lock.unlock()
        return made
    }

    private static func contrast(_ c: RGBA) -> UIColor { c.luminance > 0.6 ? .black : .white }

    private static func draw(_ look: TextLook) -> UIImage {
        let font = FontBook.uiFont(look.font, size: baseSize)
        let size = font.pointSize
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = look.align == .left ? .left : (look.align == .right ? .right : .center)
        paragraph.lineHeightMultiple = 0.98

        var textColor = look.color.ui
        var background: UIColor?
        switch look.style {
        case .pill, .tape:
            background = look.color.ui
            textColor = contrast(look.color)
        case .glass:
            background = look.color.luminance > 0.5 ? UIColor(white: 0, alpha: 0.45) : UIColor(white: 1, alpha: 0.6)
        case .neon:
            textColor = UIColor(red: CGFloat(look.color.r * 0.35 + 0.65), green: CGFloat(look.color.g * 0.35 + 0.65),
                                blue: CGFloat(look.color.b * 0.35 + 0.65), alpha: 1)
        default:
            break
        }

        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
        if look.style == .outline {
            attributes[.strokeColor] = look.color.ui
            attributes[.strokeWidth] = 5.0
        }
        let words = look.text.isEmpty ? " " : look.text
        let string = NSAttributedString(string: words, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(string as CFAttributedString)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                               CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let textW = min(maxWidth, ceil(fit.width) + 2)
        let textH = ceil(fit.height) + 2
        let padX: CGFloat, padY: CGFloat
        switch look.style {
        case .pill, .glass, .tape: padX = size * 0.5; padY = size * 0.26
        case .neon: padX = size * 0.6; padY = size * 0.6
        default: padX = size * 0.22; padY = size * 0.22
        }
        let canvas = CGSize(width: textW + padX * 2, height: textH + padY * 2)

        return UIGraphicsImageRenderer(size: canvas, format: Renderer.format()).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: canvas.height)
            cg.scaleBy(x: 1, y: -1)
            let path = CGPath(rect: CGRect(x: padX, y: padY, width: textW, height: textH), transform: nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)

            if let background = background {
                let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
                var origins = [CGPoint](repeating: .zero, count: lines.count)
                CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
                var rects: [CGRect] = []
                for (i, line) in lines.enumerated() {
                    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
                        - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                    guard width > 1 else { continue }
                    let o = origins[i]
                    rects.append(CGRect(x: padX + o.x - size * 0.32, y: padY + o.y - descent - size * 0.14,
                                        width: width + size * 0.64, height: ascent + descent + size * 0.28))
                }
                background.setFill()
                if look.style == .tape {
                    let all = rects.reduce(rects.first ?? .zero) { $0.union($1) }.insetBy(dx: -size * 0.08, dy: -size * 0.06)
                    cg.addPath(tape(all, tooth: size * 0.12))
                    cg.fillPath()
                } else {
                    for r in rects {
                        cg.addPath(UIBezierPath(roundedRect: r, cornerRadius: min(r.height / 2, size * 0.3)).cgPath)
                    }
                    cg.fillPath()
                }
            }

            switch look.style {
            case .plain, .outline:
                cg.setShadow(offset: CGSize(width: 0, height: -size * 0.04), blur: size * 0.12,
                             color: UIColor(white: 0, alpha: look.color.luminance > 0.35 ? 0.45 : 0.15).cgColor)
                CTFrameDraw(frame, cg)
            case .neon:
                cg.setShadow(offset: .zero, blur: size * 0.55, color: look.color.ui.cgColor)
                CTFrameDraw(frame, cg)
                cg.setShadow(offset: .zero, blur: size * 0.22, color: look.color.ui.cgColor)
                CTFrameDraw(frame, cg)
                cg.setShadow(offset: .zero, blur: size * 0.06, color: look.color.ui.withAlphaComponent(0.9).cgColor)
                CTFrameDraw(frame, cg)
            default:
                CTFrameDraw(frame, cg)
            }
        }
    }

    /// A label-tape strip with zig-zag ends.
    private static func tape(_ r: CGRect, tooth: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let steps = max(2, Int(r.height / (tooth * 2)))
        let h = r.height / CGFloat(steps)
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        for i in 0..<steps {
            path.addLine(to: CGPoint(x: r.maxX - tooth, y: r.minY + h * (CGFloat(i) + 0.5)))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY + h * CGFloat(i + 1)))
        }
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        for i in (0..<steps).reversed() {
            path.addLine(to: CGPoint(x: r.minX + tooth, y: r.minY + h * (CGFloat(i) + 0.5)))
            path.addLine(to: CGPoint(x: r.minX, y: r.minY + h * CGFloat(i)))
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Photo frames, post cards and collages

enum Subjects {
    /// The main picture of a page: the card, the collage or the framed photo,
    /// with the filter applied. Preview uses the smaller copies.
    static func render(_ page: ComposerPage, preview: Bool, accent: UIColor, part: Cards.Part = .all) -> UIImage? {
        func filtered(_ image: UIImage) -> UIImage {
            Filters.apply(image, look: page.filter, strength: page.strength, adjust: page.adjust, accent: accent)
        }
        if let card = page.card {
            return Cards.render(card, image: filtered(preview ? card.preview : card.image), style: page.cardStyle,
                                scale: preview ? 0.6 : 1, part: part)
        }
        let photos = page.photos.map { filtered(preview ? $0.preview : $0.image) }
        guard let first = photos.first else { return nil }
        if photos.count > 1 {
            let layout = page.layout.fits(photos.count) ? page.layout : CollageLayout.preferred(for: photos.count)
            return Collage.render(photos, layout: layout, seed: page.seed, scale: preview ? 0.6 : 1)
        }
        return Frames.render(first, frame: page.frame)
    }
}

enum Frames {
    static func render(_ image: UIImage, frame: PhotoFrame) -> UIImage {
        let size = image.size
        let short = min(size.width, size.height)
        switch frame {
        case .plain:
            return image
        case .rounded:
            return UIGraphicsImageRenderer(size: size, format: Renderer.format()).image { _ in
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: short * 0.06).addClip()
                image.draw(at: .zero)
            }
        case .polaroid:
            let side = size.width * 0.055, bottom = size.width * 0.24
            let outer = CGSize(width: size.width + side * 2, height: size.height + side + bottom)
            return UIGraphicsImageRenderer(size: outer, format: Renderer.format()).image { ctx in
                UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1).setFill()
                ctx.cgContext.fill(CGRect(origin: .zero, size: outer))
                image.draw(in: CGRect(x: side, y: side, width: size.width, height: size.height))
            }
        case .outline:
            let border = short * 0.035
            let outer = CGSize(width: size.width + border * 2, height: size.height + border * 2)
            return UIGraphicsImageRenderer(size: outer, format: Renderer.format()).image { _ in
                let all = CGRect(origin: .zero, size: outer)
                UIColor.white.setFill()
                UIBezierPath(roundedRect: all, cornerRadius: short * 0.05).fill()
                UIBezierPath(roundedRect: all.insetBy(dx: border, dy: border), cornerRadius: short * 0.03).addClip()
                image.draw(in: all.insetBy(dx: border, dy: border))
            }
        }
    }
}

enum Cards {
    enum Part {
        /// The whole card.
        case all
        /// Without the play mark: a real video goes on top.
        case behindVideo
        /// Only what sits on top of the picture (the handle in Clean).
        case overVideo
    }

    static func corner(_ style: CardStyle) -> CGFloat { style == .polaroid ? 0 : (style == .clean ? 36 : 22) }

    static func render(_ card: PostCard, image: UIImage, style: CardStyle, scale: CGFloat, part: Part = .all,
                       imageRect: ((CGRect) -> Void)? = nil) -> UIImage {
        let W: CGFloat = 1000 * scale
        let u = W / 1000
        let pad: CGFloat = style == .clean ? 0 : 26 * u
        let imgW = W - pad * 2
        let imgH = min(imgW * 1.6, imgW * image.size.height / max(1, image.size.width))
        let dark = style == .dark
        let ink = dark ? UIColor.white : UIColor(white: 0.08, alpha: 1)
        let sub = dark ? UIColor(white: 1, alpha: 0.65) : UIColor(white: 0.25, alpha: 1)
        let headerH: CGFloat = (style == .header || style == .caption || style == .dark) ? 96 * u : 0
        let handleFont = FontBook.uiFont("modern", size: 34 * u)
        let captionFont = UIFont.systemFont(ofSize: 31 * u, weight: .regular)

        var captionText: NSAttributedString?
        var captionH: CGFloat = 0
        if style == .caption, !card.caption.isEmpty {
            let clipped = card.caption.count > 140 ? String(card.caption.prefix(137)) + "\u{2026}" : card.caption
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 4 * u
            let text = NSMutableAttributedString(string: card.handle + "  ", attributes: [
                .font: UIFont.systemFont(ofSize: 31 * u, weight: .bold), .foregroundColor: ink, .paragraphStyle: para,
            ])
            text.append(NSAttributedString(string: clipped, attributes: [.font: captionFont, .foregroundColor: sub, .paragraphStyle: para]))
            captionText = text
            let bounds = text.boundingRect(with: CGSize(width: imgW - 8 * u, height: 200 * u),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            captionH = min(ceil(bounds.height), 3 * 42 * u) + 30 * u
        }
        let polaroidH: CGFloat = style == .polaroid ? 150 * u : 0
        let H = pad + headerH + imgH + captionH + polaroidH + pad
        let size = CGSize(width: W, height: H)

        return UIGraphicsImageRenderer(size: size, format: Renderer.format()).image { ctx in
            let cg = ctx.cgContext
            let all = CGRect(origin: .zero, size: size)
            if part == .overVideo {
                if style == .clean { handlePill(card, u: u, imgRect: CGRect(x: 0, y: 0, width: imgW, height: imgH)) }
                return
            }
            switch style {
            case .clean:
                break
            case .polaroid:
                UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1).setFill()
                cg.fill(all)
            default:
                (dark ? UIColor(white: 0.09, alpha: 1) : UIColor.white).setFill()
                UIBezierPath(roundedRect: all, cornerRadius: 40 * u).fill()
            }

            var y = pad
            if headerH > 0 {
                let avatarD = 60 * u
                let avatarRect = CGRect(x: pad + 4 * u, y: y + (headerH - avatarD) / 2 - 6 * u, width: avatarD, height: avatarD)
                cg.saveGState()
                UIBezierPath(ovalIn: avatarRect).addClip()
                if let avatar = card.avatar {
                    Renderer.drawFilling(avatar, in: avatarRect)
                } else {
                    UIColor(white: 0.6, alpha: 1).setFill()
                    cg.fill(avatarRect)
                }
                cg.restoreGState()
                let name = NSAttributedString(string: card.handle, attributes: [.font: handleFont, .foregroundColor: ink])
                let nameSize = name.size()
                name.draw(at: CGPoint(x: avatarRect.maxX + 18 * u, y: avatarRect.midY - nameSize.height / 2))
                y += headerH
            }

            let imgRect = CGRect(x: pad, y: y, width: imgW, height: imgH)
            imageRect?(imgRect)
            cg.saveGState()
            UIBezierPath(roundedRect: imgRect, cornerRadius: corner(style) * u).addClip()
            Renderer.drawFilling(image, in: imgRect)
            cg.restoreGState()
            if card.isReel && part == .all { playMark(cg, center: CGPoint(x: imgRect.midX, y: imgRect.midY), size: 120 * u) }
            y += imgH

            if let text = captionText {
                text.draw(with: CGRect(x: pad + 4 * u, y: y + 20 * u, width: imgW - 8 * u, height: captionH - 24 * u),
                          options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], context: nil)
            }
            if style == .polaroid {
                let hand = FontBook.uiFont("caveat", size: 52 * u)
                let name = NSAttributedString(string: card.handle.isEmpty ? "" : "@" + card.handle, attributes: [
                    .font: hand, .foregroundColor: UIColor(white: 0.15, alpha: 1),
                ])
                let s = name.size()
                name.draw(at: CGPoint(x: W / 2 - s.width / 2, y: y + (polaroidH + pad - s.height) / 2))
            }
            if style == .clean { handlePill(card, u: u, imgRect: imgRect) }
        }
    }

    private static func handlePill(_ card: PostCard, u: CGFloat, imgRect: CGRect) {
        guard !card.handle.isEmpty else { return }
        let label = NSAttributedString(string: "@" + card.handle, attributes: [
            .font: FontBook.uiFont("modern", size: 30 * u), .foregroundColor: UIColor.white,
        ])
        let s = label.size()
        let pill = CGRect(x: 24 * u, y: imgRect.maxY - s.height - 50 * u, width: s.width + 36 * u, height: s.height + 18 * u)
        UIColor(white: 0, alpha: 0.5).setFill()
        UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2).fill()
        label.draw(at: CGPoint(x: pill.minX + 18 * u, y: pill.minY + 9 * u))
    }

    private static func playMark(_ cg: CGContext, center: CGPoint, size: CGFloat) {
        let circle = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        UIColor(white: 0, alpha: 0.35).setFill()
        cg.fillEllipse(in: circle)
        UIColor.white.setFill()
        let t = size * 0.22
        cg.move(to: CGPoint(x: center.x - t * 0.7, y: center.y - t))
        cg.addLine(to: CGPoint(x: center.x + t, y: center.y))
        cg.addLine(to: CGPoint(x: center.x - t * 0.7, y: center.y + t))
        cg.closePath()
        cg.fillPath()
    }
}

enum Collage {
    static func render(_ photos: [UIImage], layout: CollageLayout, seed: Int, scale: CGFloat) -> UIImage {
        let W: CGFloat = 1080 * scale
        let gap = 14 * scale, radius = 22 * scale
        var cells: [CGRect] = []
        var size = CGSize(width: W, height: W * 1.25)
        switch layout {
        case .row:
            size = CGSize(width: W, height: W * 0.9)
            let w = (W - gap) / 2
            cells = [CGRect(x: 0, y: 0, width: w, height: size.height), CGRect(x: w + gap, y: 0, width: w, height: size.height)]
        case .column:
            let h = (size.height - gap) / 2
            cells = [CGRect(x: 0, y: 0, width: W, height: h), CGRect(x: 0, y: h + gap, width: W, height: h)]
        case .feature:
            let big = W * 0.58
            let small = W - big - gap
            let h = (size.height - gap) / 2
            cells = [CGRect(x: 0, y: 0, width: big, height: size.height),
                     CGRect(x: big + gap, y: 0, width: small, height: h),
                     CGRect(x: big + gap, y: h + gap, width: small, height: h)]
        case .grid:
            let w = (W - gap) / 2, h = (size.height - gap) / 2
            cells = [CGRect(x: 0, y: 0, width: w, height: h), CGRect(x: w + gap, y: 0, width: w, height: h)]
            if photos.count == 3 {
                cells.append(CGRect(x: 0, y: h + gap, width: W, height: h))
            } else {
                cells.append(CGRect(x: 0, y: h + gap, width: w, height: h))
                cells.append(CGRect(x: w + gap, y: h + gap, width: w, height: h))
            }
        case .scatter:
            return scatter(photos, size: size, seed: seed, scale: scale)
        }
        return UIGraphicsImageRenderer(size: size, format: Renderer.format()).image { ctx in
            for (photo, cell) in zip(photos, cells) {
                ctx.cgContext.saveGState()
                UIBezierPath(roundedRect: cell, cornerRadius: radius).addClip()
                Renderer.drawFilling(photo, in: cell)
                ctx.cgContext.restoreGState()
            }
        }
    }

    /// Prints tossed on the page.
    private static func scatter(_ photos: [UIImage], size: CGSize, seed: Int, scale: CGFloat) -> UIImage {
        var random = Renderer.Seeded(seed + 31)
        let count = photos.count
        return UIGraphicsImageRenderer(size: size, format: Renderer.format()).image { ctx in
            let cg = ctx.cgContext
            for (i, photo) in photos.enumerated() {
                let printW = size.width * (count > 2 ? 0.56 : 0.66)
                let inner = Renderer.fit(photo.size, in: CGSize(width: printW * 0.9, height: printW * 0.9))
                let side = printW * 0.05
                let card = CGSize(width: inner.width + side * 2, height: inner.height + side + printW * 0.16)
                let col = CGFloat(i % 2), row = CGFloat(i / 2)
                let rows = CGFloat((count + 1) / 2)
                let cx = size.width * (count == 2 ? (0.36 + 0.28 * CGFloat(i)) : (0.3 + 0.4 * col)) + (random.next() - 0.5) * 40 * scale
                let cy = size.height * ((row + 0.5) / rows) + (random.next() - 0.5) * 40 * scale
                let angle = (random.next() - 0.5) * 0.32
                cg.saveGState()
                cg.translateBy(x: cx, y: cy)
                cg.rotate(by: angle)
                cg.setShadow(offset: CGSize(width: 0, height: 10 * scale), blur: 24 * scale, color: UIColor(white: 0, alpha: 0.35).cgColor)
                let frame = CGRect(x: -card.width / 2, y: -card.height / 2, width: card.width, height: card.height)
                UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1).setFill()
                cg.fill(frame)
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                photo.draw(in: CGRect(x: frame.minX + side, y: frame.minY + side, width: inner.width, height: inner.height))
                cg.restoreGState()
            }
        }
    }
}

// MARK: - The finished picture

enum Composite {
    /// How much of the canvas the main picture fills at scale 1.
    static let margin: CGFloat = 0.86

    enum Layer {
        case all
        /// Everything behind a story video.
        case behindVideo
        /// Everything on top of it: words, stickers and drawing.
        case overVideo
    }

    /// Where a picture's own points land on the canvas.
    static func placement(_ page: ComposerPage, subject: CGSize, canvas: CGSize) -> CGAffineTransform {
        let fit = Renderer.fit(subject, in: CGSize(width: canvas.width * margin, height: canvas.height * margin))
        let k = fit.width * page.scale / max(1, subject.width)
        return CGAffineTransform(translationX: -subject.width / 2, y: -subject.height / 2)
            .concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(page.angle)))
            .concatenating(CGAffineTransform(translationX: canvas.width / 2 + page.offset.width * canvas.width,
                                             y: canvas.height / 2 + page.offset.height * canvas.width))
    }

    static func render(_ page: ComposerPage, size: CGSize, accent: UIColor, layer: Layer = .all) -> UIImage {
        var background: UIImage?
        var subject: UIImage?
        if layer == .overVideo {
            if let card = page.card {
                subject = Cards.render(card, image: card.image, style: page.cardStyle, scale: 1, part: .overVideo)
            }
        } else {
            background = Backdrops.render(page.backdrop, size: size, base: page.baseImage,
                                          palette: Renderer.palette(page.basePreview),
                                          solid: page.solid.ui, seed: page.seed, accent: accent)
            subject = Subjects.render(page, preview: false, accent: accent, part: layer == .all ? .all : .behindVideo)
        }

        return UIGraphicsImageRenderer(size: size, format: Renderer.format(opaque: layer != .overVideo)).image { ctx in
            let cg = ctx.cgContext
            background?.draw(in: CGRect(origin: .zero, size: size))

            if let subject = subject {
                cg.saveGState()
                if layer != .overVideo {
                    cg.setShadow(offset: CGSize(width: 0, height: size.width * 0.016), blur: size.width * 0.04,
                                 color: UIColor(white: 0, alpha: 0.35).cgColor)
                }
                cg.concatenate(placement(page, subject: subject.size, canvas: size))
                subject.draw(in: CGRect(origin: .zero, size: subject.size))
                cg.restoreGState()
            }
            guard layer != .behindVideo else { return }

            let unit = size.width / 1080
            for item in page.texts where !item.text.isEmpty {
                let art = TextArt.image(item.look)
                let w = art.size.width * unit * item.scale, h = art.size.height * unit * item.scale
                cg.saveGState()
                cg.translateBy(x: item.pos.x * size.width, y: item.pos.y * size.height)
                cg.rotate(by: CGFloat(item.angle))
                art.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                cg.restoreGState()
            }

            if !page.drawing.strokes.isEmpty, page.drawSize.width > 0 {
                let k = size.width / page.drawSize.width
                let ink = page.drawing.image(from: CGRect(origin: .zero, size: page.drawSize), scale: k)
                // Same proportions as drawn, also after switching 4:5 and 1:1.
                ink.draw(in: CGRect(x: 0, y: 0, width: size.width, height: page.drawSize.height * k))
            }
        }
    }
}
