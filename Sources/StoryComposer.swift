import SwiftUI
import UIKit
import PhotosUI
import CoreImage
import CoreImage.CIFilterBuiltins

enum StoryBackdrop: CaseIterable {
    case blur, black, accent

    var icon: String {
        switch self {
        case .blur: return "drop.halffull"
        case .black: return "circle.fill"
        case .accent: return "paintpalette.fill"
        }
    }
}

/// Lumen's story composer: pick a photo, place it on a full 9:16 story over a
/// blurred, black or accent background, add text, and hand the finished
/// picture to Instagram's own story upload.
struct StoryComposer: View {
    let onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var settings: LumenSettings

    @State private var photo: UIImage?
    @State private var blurred: UIImage?
    @State private var showPicker = true
    @State private var backdrop: StoryBackdrop = .blur
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    /// Photo offset as a fraction of the story's width.
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var text = ""
    @State private var editingText = false
    /// Text centre as a fraction of the story's width and height.
    @State private var textPos = CGPoint(x: 0.5, y: 0.78)
    @State private var textDragStart: CGPoint?
    @State private var textColor = 0
    @State private var sending = false
    @FocusState private var textFocused: Bool

    private var textColors: [UIColor] { [.white, .black, settings.accent.uiColor] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let photo = photo {
                VStack(spacing: 12) {
                    topBar
                    GeometryReader { geo in
                        let size = canvasSize(in: geo.size)
                        canvas(photo: photo, size: size)
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                    bottomBar
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }
        }
        .sheet(isPresented: $showPicker, onDismiss: {
            if photo == nil { dismiss() }
        }) {
            PhotoPicker { image in
                showPicker = false
                if let image = image { load(image) }
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Canvas

    private func canvasSize(in space: CGSize) -> CGSize {
        let width = max(1, min(space.width, space.height * 9 / 16))
        return CGSize(width: width, height: width * 16 / 9)
    }

    private func canvas(photo: UIImage, size: CGSize) -> some View {
        let fit = StoryRenderer.fit(photo.size, in: size)
        return ZStack {
            backdropView(size: size)
            Image(uiImage: photo)
                .resizable()
                .frame(width: fit.width * scale, height: fit.height * scale)
                .shadow(color: Color.black.opacity(0.35), radius: 12, y: 6)
                .offset(x: offset.width * size.width, y: offset.height * size.width)
            if editingText || !text.isEmpty {
                textLayer(size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .gesture(photoGesture(size: size))
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { toggleFill(photo: photo, size: size) }
        }
    }

    @ViewBuilder
    private func backdropView(size: CGSize) -> some View {
        switch backdrop {
        case .blur:
            if let blurred = blurred {
                Image(uiImage: blurred)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay(Color.black.opacity(0.25))
            } else {
                Color.black
            }
        case .black:
            Color.black
        case .accent:
            LinearGradient(colors: [settings.accent.color, Color.black], startPoint: .top, endPoint: .bottom)
        }
    }

    private func textLayer(size: CGSize) -> some View {
        let fontSize = size.width * 0.075
        return Group {
            if editingText {
                TextField("Type something", text: $text, axis: .vertical)
                    .focused($textFocused)
                    .multilineTextAlignment(.center)
                    .tint(settings.accent.lightColor)
            } else {
                Text(text)
                    .multilineTextAlignment(.center)
                    .onTapGesture {
                        editingText = true
                        textFocused = true
                    }
            }
        }
        .font(storyFont(fontSize))
        .foregroundStyle(Color(uiColor: textColors[textColor]))
        .shadow(color: Color.black.opacity(textColor == 1 ? 0 : 0.45), radius: 4, y: 2)
        .frame(width: size.width * 0.84)
        .position(x: textPos.x * size.width, y: textPos.y * size.height)
        .gesture(
            DragGesture()
                .onChanged { value in
                    let start = textDragStart ?? textPos
                    if textDragStart == nil { textDragStart = textPos }
                    textPos = CGPoint(x: min(max(start.x + value.translation.width / size.width, 0.12), 0.88),
                                      y: min(max(start.y + value.translation.height / size.height, 0.06), 0.94))
                }
                .onEnded { _ in textDragStart = nil }
        )
    }

    private func storyFont(_ size: CGFloat) -> Font {
        settings.theme.isOverride
            ? .custom("Rajdhani-Bold", size: size)
            : .system(size: size, weight: .bold, design: .rounded)
    }

    private func photoGesture(size: CGSize) -> some Gesture {
        let drag = DragGesture()
            .onChanged { value in
                offset = CGSize(width: lastOffset.width + value.translation.width / size.width,
                                height: lastOffset.height + value.translation.height / size.width)
            }
            .onEnded { _ in lastOffset = offset }
        let pinch = MagnificationGesture()
            .onChanged { value in scale = min(max(lastScale * value, 0.3), 6) }
            .onEnded { _ in lastScale = scale }
        return SimultaneousGesture(drag, pinch)
    }

    /// Double-tap: fill the whole story with the photo, or fit it back.
    private func toggleFill(photo: UIImage, size: CGSize) {
        let fit = StoryRenderer.fit(photo.size, in: size)
        let fill = max(size.width / fit.width, size.height / fit.height)
        scale = scale < fill * 0.98 ? fill : 1
        lastScale = scale
        offset = .zero
        lastOffset = .zero
    }

    // MARK: Controls

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 42, height: 42)
            }
            Spacer()
            if editingText {
                Button("Done") {
                    editingText = false
                    textFocused = false
                }
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 10)
            } else {
                Button { showPicker = true } label: {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 42, height: 42)
                }
            }
        }
        .foregroundStyle(Color.white)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            tool(backdrop.icon) {
                let all = StoryBackdrop.allCases
                let next = ((all.firstIndex(of: backdrop) ?? 0) + 1) % all.count
                withAnimation(.easeInOut(duration: 0.2)) { backdrop = all[next] }
            }
            tool("textformat") {
                editingText = true
                textFocused = true
            }
            if !text.isEmpty {
                tool("circle.lefthalf.filled") { textColor = (textColor + 1) % textColors.count }
            }
            Spacer()
            Button(action: share) {
                HStack(spacing: 8) {
                    if sending { ProgressView().tint(Color.black) }
                    Text("Add to story")
                        .font(.system(size: 16, weight: .bold))
                }
                .foregroundStyle(Color.black)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(Capsule().fill(settings.accent.lightColor))
            }
            .disabled(sending)
        }
    }

    private func tool(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
    }

    // MARK: Photo in, story out

    private func load(_ image: UIImage) {
        let upright = StoryRenderer.prepared(image)
        photo = upright
        blurred = nil
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
        DispatchQueue.global(qos: .userInitiated).async {
            let soft = StoryRenderer.blurred(upright)
            DispatchQueue.main.async { blurred = soft }
        }
    }

    private func share() {
        guard let photo = photo else { return }
        sending = true
        editingText = false
        textFocused = false
        let spec = StoryRenderer.Spec(photo: photo, blurred: blurred, backdrop: backdrop,
                                      accent: settings.accent.uiColor, scale: scale, offset: offset,
                                      text: text, textPos: textPos, textColor: textColors[textColor],
                                      rajdhani: settings.theme.isOverride)
        DispatchQueue.global(qos: .userInitiated).async {
            let story = StoryRenderer.render(spec)
            DispatchQueue.main.async {
                sending = false
                onDone(story)
                dismiss()
            }
        }
    }
}

/// Draws the finished 1080x1920 story exactly as the composer shows it.
enum StoryRenderer {
    struct Spec {
        let photo: UIImage
        let blurred: UIImage?
        let backdrop: StoryBackdrop
        let accent: UIColor
        let scale: CGFloat
        let offset: CGSize
        let text: String
        let textPos: CGPoint
        let textColor: UIColor
        let rajdhani: Bool
    }

    static let size = CGSize(width: 1080, height: 1920)

    static func fit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        let ratio = min(box.width / image.width, box.height / image.height)
        return CGSize(width: image.width * ratio, height: image.height * ratio)
    }

    /// Upright and at most 2160px on its long side.
    static func prepared(_ image: UIImage) -> UIImage {
        let longSide = max(image.size.width, image.size.height)
        let ratio = longSide > 2160 ? 2160 / longSide : 1
        if ratio == 1 && image.imageOrientation == .up { return image }
        let target = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func blurred(_ image: UIImage) -> UIImage? {
        let ratio = 360 / max(image.size.width, image.size.height, 1)
        let small = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let shrunk = UIGraphicsImageRenderer(size: small, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: small))
        }
        guard let input = CIImage(image: shrunk) else { return nil }
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = input.clampedToExtent()
        filter.radius = 18
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func render(_ s: Spec) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let full = CGRect(origin: .zero, size: size)
            UIColor.black.setFill()
            ctx.fill(full)
            switch s.backdrop {
            case .blur:
                if let soft = s.blurred {
                    drawFilling(soft, in: full)
                    UIColor.black.withAlphaComponent(0.25).setFill()
                    ctx.fill(full)
                }
            case .black:
                break
            case .accent:
                let colors = [s.accent.cgColor, UIColor.black.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                }
            }

            let fitted = fit(s.photo.size, in: size)
            let width = fitted.width * s.scale
            let height = fitted.height * s.scale
            let cx = size.width / 2 + s.offset.width * size.width
            let cy = size.height / 2 + s.offset.height * size.width
            ctx.cgContext.saveGState()
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 18), blur: 36,
                                    color: UIColor.black.withAlphaComponent(0.35).cgColor)
            s.photo.draw(in: CGRect(x: cx - width / 2, y: cy - height / 2, width: width, height: height))
            ctx.cgContext.restoreGState()

            let words = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return }
            let fontSize = size.width * 0.075
            let font = s.rajdhani ? (UIFont(name: "Rajdhani-Bold", size: fontSize) ?? rounded(fontSize)) : rounded(fontSize)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: s.textColor,
                                                             .paragraphStyle: paragraph]
            if s.textColor != .black {
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.45)
                shadow.shadowBlurRadius = 10
                shadow.shadowOffset = CGSize(width: 0, height: 5)
                attributes[.shadow] = shadow
            }
            let maxWidth = size.width * 0.84
            let string = NSAttributedString(string: words, attributes: attributes)
            let box = string.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let origin = CGPoint(x: s.textPos.x * size.width - maxWidth / 2,
                                 y: s.textPos.y * size.height - box.height / 2)
            string.draw(with: CGRect(origin: origin, size: CGSize(width: maxWidth, height: ceil(box.height))),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
    }

    private static func rounded(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    private static func drawFilling(_ image: UIImage, in rect: CGRect) {
        let ratio = max(rect.width / image.size.width, rect.height / image.size.height)
        let width = image.size.width * ratio
        let height = image.size.height * ratio
        image.draw(in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
    }
}

/// The system photo picker (it runs outside Lumen, so no library access is needed).
struct PhotoPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (UIImage?) -> Void

        init(onPick: @escaping (UIImage?) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
                onPick(nil)
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async { self.onPick(object as? UIImage) }
            }
        }
    }
}
