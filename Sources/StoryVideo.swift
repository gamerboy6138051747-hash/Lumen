import UIKit
import AVFoundation
import CoreImage
import Photos

/// Turns a story made from a video post into a real video: the post plays
/// inside its card, on your background, with your words on top, sound kept.
enum StoryVideo {
    /// Instagram's limit for one story.
    static let maxSeconds: Double = 60

    static func make(_ page: ComposerPage, size: CGSize, accent: UIColor) async -> URL? {
        guard let card = page.card, let remote = card.video,
              let source = await LumenNet.file(remote, ext: "mp4") else { return nil }
        defer { try? FileManager.default.removeItem(at: source) }

        var window = CGRect.zero
        let cardImage = Cards.render(card, image: card.image, style: page.cardStyle, scale: 1,
                                     imageRect: { window = $0 })
        let toCanvas = Composite.placement(page, subject: cardImage.size, canvas: size)
        let maskImage = UIGraphicsImageRenderer(size: size, format: Renderer.format()).image { ctx in
            ctx.cgContext.concatenate(toCanvas)
            UIColor.white.setFill()
            UIBezierPath(roundedRect: window, cornerRadius: Cards.corner(page.cardStyle)).fill()
        }
        guard window.width > 1,
              let back = CIImage(image: Composite.render(page, size: size, accent: accent, layer: .behindVideo)),
              let front = CIImage(image: Composite.render(page, size: size, accent: accent, layer: .overVideo)),
              let mask = CIImage(image: maskImage) else { return nil }

        let look = page.filter, strength = page.strength, adjust = page.adjust
        let rect = window
        let canvas = CGRect(origin: .zero, size: size)
        // The composer counts from the top, video frames from the bottom.
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)

        let asset = AVURLAsset(url: source)
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let frame = Filters.process(request.sourceImage, look: look, strength: strength, adjust: adjust, accent: accent)
            let e = frame.extent
            let k = max(rect.width / max(1, e.width), rect.height / max(1, e.height))
            let upright = CGAffineTransform(translationX: -e.minX, y: -e.minY)
                .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: e.height))
            let inCard = upright
                .concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: rect.midX - e.width * k / 2, y: rect.midY - e.height * k / 2))
            let placed = frame.transformed(by: inCard.concatenating(toCanvas).concatenating(flip)).composited(over: back)
            let masked = placed.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: mask,
            ])
            request.finish(with: front.composited(over: masked).cropped(to: canvas), context: nil)
        })
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: 30)

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("story-" + UUID().uuidString + ".mp4")
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        export.videoComposition = composition
        if let duration = try? await asset.load(.duration), duration.seconds > maxSeconds {
            export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        }
        await export.export()
        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            return nil
        }
        return out
    }
}

/// Everything Lumen puts in your photo library goes through here.
enum PhotoSaver {
    enum Item {
        case image(UIImage)
        case video(URL)
    }

    /// Nil when everything was saved, otherwise what went wrong.
    static func save(_ items: [Item]) async -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "Allow Photos access for Lumen in Settings"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in items {
                    switch item {
                    case let .image(image):
                        _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
                    case let .video(file):
                        PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: nil)
                    }
                }
            }
            return nil
        } catch {
            return "Could not save"
        }
    }
}
