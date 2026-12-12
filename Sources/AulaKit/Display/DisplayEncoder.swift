import CoreGraphics
import Foundation
import ImageIO

/// Converts images and animated GIFs into the F75 Max screen format.
///
/// Stream layout (verified on hardware, 128×128, up to 255 frames):
/// - 256-byte header: `[0]` frame count, `[1 + i]` delay of frame `i` in 2 ms units (30–500 ms).
/// - Each frame: 128×128 RGB565, little-endian.
/// - Zero-padded to a whole number of 4096-byte chunks.
public enum DisplayEncoder {
    public static let width = 128
    public static let height = 128
    public static let headerLength = 256
    public static let maxFrames = 255
    public static let chunkLength = 4096
    public static let bytesPerFrame = width * height * 2
    public static let delayRange = 30...500

    /// Playback speed multiplier for GIF/animation playback (EP1-4 / BUG-2).
    /// The raw value is the speed factor: delays are divided by it before
    /// being clamped to `delayRange`.
    public enum PlaybackSpeed: Double, CaseIterable, Sendable {
        case halfSpeed = 0.5
        case normalSpeed = 1.0
        case fastSpeed = 1.5
        case doubleSpeed = 2.0

        public var factor: Double { rawValue }

        public var title: String {
            switch self {
            case .halfSpeed: String(localized: "0.5x", bundle: .module)
            case .normalSpeed: String(localized: "1.0x", bundle: .module)
            case .fastSpeed: String(localized: "1.5x", bundle: .module)
            case .doubleSpeed: String(localized: "2.0x", bundle: .module)
            }
        }

        /// `normalize(milliseconds / factor)`: 2x halves the delay, 0.5x doubles it.
        /// The result always lies in `delayRange` (30...500 ms).
        public func scaledDelayMilliseconds(_ milliseconds: Int) -> Int {
            DisplayEncoder.normalizedDelayMilliseconds(Int((Double(milliseconds) / rawValue).rounded()))
        }
    }

    /// Clamps a frame delay to the hardware range `delayRange` (30...500 ms).
    ///
    /// Policy for out-of-range values (the hardware minimum frame delay is
    /// 30 ms — no lower limit is invented here): 0 and anything below 30 ms
    /// (common in GIFs tuned for 60 fps) play back at 30 ms, so fast sources
    /// stretch in duration rather than running at an unverified rate.
    /// Anything above 500 ms — including delays accumulated while sampling
    /// down a >255-frame source — saturates at 500 ms; the excess duration
    /// cannot be represented in the 2 ms-unit delay byte and is dropped.
    public static func normalizedDelayMilliseconds(_ milliseconds: Int) -> Int {
        min(max(milliseconds, delayRange.lowerBound), delayRange.upperBound)
    }

    /// Pan & zoom applied on top of a `FitMode` when drawing (EP1-3).
    ///
    /// `zoom` is clamped to 1...4 and `panX`/`panY` to -1...1 (negative pans
    /// left/up). It composes with `.fit`/`.fill` by scaling the fitted draw
    /// rect about its centre by `zoom`, then translating it by
    /// `pan * max(0, (scaledSize - screenSize) / 2)` per axis — so panning
    /// can never reveal a black edge the fitted image could have covered,
    /// and an axis whose scaled size still fits inside the screen (e.g. the
    /// letterboxed axis of `.fit` at 1x) simply does not pan.
    /// `.stretch` ignores the crop entirely (the image always fills the
    /// screen exactly, so there is nothing to pan or zoom).
    public struct CropTransform: Equatable, Codable, Sendable {
        public static let zoomRange = 1.0...4.0
        public static let panRange = -1.0...1.0
        public static let identity = CropTransform(zoom: 1, panX: 0, panY: 0)

        public var zoom: Double
        public var panX: Double
        public var panY: Double

        public init(zoom: Double = 1, panX: Double = 0, panY: Double = 0) {
            self.zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            self.panX = min(max(panX, Self.panRange.lowerBound), Self.panRange.upperBound)
            self.panY = min(max(panY, Self.panRange.lowerBound), Self.panRange.upperBound)
        }

        public var isIdentity: Bool { clamped == .identity }

        /// A copy with every component clamped to its documented range.
        /// (Values assigned after `init` are re-clamped here, and the encoder
        /// always draws using the clamped copy.)
        public var clamped: CropTransform { CropTransform(zoom: zoom, panX: panX, panY: panY) }

        public func with(zoom: Double? = nil, panX: Double? = nil, panY: Double? = nil) -> CropTransform {
            CropTransform(zoom: zoom ?? self.zoom, panX: panX ?? self.panX, panY: panY ?? self.panY)
        }

        /// The rect to draw an `imageWidth`×`imageHeight` source into.
        public func drawRect(imageWidth: Int, imageHeight: Int, fit: FitMode) -> CGRect {
            DisplayEncoder.drawRect(imageWidth: imageWidth, imageHeight: imageHeight, fit: fit, crop: self)
        }
    }

    public enum FitMode: String, CaseIterable, Codable, Sendable, Identifiable {
        /// Whole image visible, letterboxed on black.
        case fit
        /// Fills the screen, cropping the edges.
        case fill
        case stretch

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .fit: String(localized: "Fit", bundle: .module)
            case .fill: String(localized: "Fill", bundle: .module)
            case .stretch: String(localized: "Stretch", bundle: .module)
            }
        }
    }

    public struct Frame: Sendable {
        /// 128×128 sRGB, already fitted.
        public let image: CGImage
        public let delayMilliseconds: Int
    }

    public enum EncoderError: LocalizedError {
        case unreadable
        case noFrames

        public var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "The file isn't an image AULA Studio can read.", bundle: .module)
            case .noFrames: String(localized: "The image has no frames.", bundle: .module)
            }
        }
    }

    /// Source-frame indices to emit for an animation of `totalCount` frames.
    ///
    /// At most `maxFrames` indices, strictly increasing, always starting at
    /// frame 0 and ending at the last source frame. Above `maxFrames` the
    /// indices are sampled uniformly with integer rounding (no floating
    /// point, and duplicates are dropped defensively so the result can never
    /// repeat or skip the final frame).
    static func sampledFrameIndices(totalCount: Int) -> [Int] {
        guard totalCount > 0 else { return [] }
        let targetCount = min(totalCount, maxFrames)
        guard targetCount > 1 else { return [0] }
        var indices: [Int] = []
        indices.reserveCapacity(targetCount)
        for i in 0..<targetCount {
            let index = (i * (totalCount - 1) + (targetCount - 1) / 2) / (targetCount - 1)
            if index != indices.last { indices.append(index) }
        }
        return indices
    }

    /// Decodes up to 255 frames and fits them to the screen.
    /// If the source has more than 255 frames, it samples them uniformly and accumulates delays
    /// so the entire animation plays through within the hardware frame limit.
    ///
    /// Every emitted delay is scaled by `playbackSpeed` and clamped to
    /// `delayRange` (see `normalizedDelayMilliseconds`), so no frame ever
    /// carries a 0 ms or >500 ms delay — including accumulated delays from
    /// sampled-down frames, which saturate at 500 ms per emitted frame.
    ///
    /// `crop` (EP1-3) is applied when drawing each frame; it defaults to
    /// `.identity`, which reproduces the historical fit-only output exactly.
    /// `.stretch` ignores `crop` (see `CropTransform`).
    public static func frames(from data: Data, fit: FitMode, playbackSpeed: PlaybackSpeed = .normalSpeed, crop: CropTransform = .identity) throws -> [Frame] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw EncoderError.unreadable }
        let totalCount = CGImageSourceGetCount(source)
        guard totalCount > 0 else { throw EncoderError.noFrames }
        guard let canvas = makeContext() else { throw EncoderError.unreadable }

        let sampled = sampledFrameIndices(totalCount: totalCount)
        let sampledSet = Set(sampled)

        // Raw (unscaled, unclamped) delays are collected first so a leftover
        // from a sampled frame that failed to render can be folded into the
        // previous emitted frame instead of being lost.
        var rawFrames: [(image: CGImage, delayMilliseconds: Int)] = []
        rawFrames.reserveCapacity(sampled.count)
        // Animated images draw each frame over the previous one.
        var accumulatedDelay = 0
        var didClearCanvas = false
        for index in 0..<totalCount {
            // Count the delay even if this frame fails to decode, so its
            // duration is carried into the next emitted frame.
            accumulatedDelay += delay(source: source, index: index)
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            if !didClearCanvas {
                canvas.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
                didClearCanvas = true
            }
            canvas.interpolationQuality = .high
            canvas.draw(image, in: drawRect(imageWidth: image.width, imageHeight: image.height, fit: fit, crop: crop))

            if sampledSet.contains(index) {
                guard let rendered = canvas.makeImage() else { continue }
                rawFrames.append((image: rendered, delayMilliseconds: accumulatedDelay))
                accumulatedDelay = 0
            }
        }
        // Leftover only remains when the final sampled frame(s) failed to
        // render; keep their duration on the last emitted frame.
        if accumulatedDelay > 0, !rawFrames.isEmpty {
            rawFrames[rawFrames.count - 1].1 += accumulatedDelay
        }
        guard !rawFrames.isEmpty else { throw EncoderError.unreadable }
        return rawFrames.map {
            Frame(image: $0.image, delayMilliseconds: playbackSpeed.scaledDelayMilliseconds($0.delayMilliseconds))
        }
    }

    /// Builds the upload stream from fitted frames.
    public static func stream(for frames: [Frame]) -> Data {
        let frames = Array(frames.prefix(maxFrames))
        let payloadLength = headerLength + frames.count * bytesPerFrame
        let chunkCount = (payloadLength + chunkLength - 1) / chunkLength
        var stream = [UInt8](repeating: 0, count: chunkCount * chunkLength)

        stream[0] = UInt8(frames.count)
        for (index, frame) in frames.enumerated() {
            stream[1 + index] = delayByte(milliseconds: frame.delayMilliseconds)
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for (index, frame) in frames.enumerated() {
            render(frame.image, into: &pixels)
            let offset = headerLength + index * bytesPerFrame
            for pixel in 0..<(width * height) {
                let red = UInt16(pixels[pixel * 4]) >> 3
                let green = UInt16(pixels[pixel * 4 + 1]) >> 2
                let blue = UInt16(pixels[pixel * 4 + 2]) >> 3
                let value = red << 11 | green << 5 | blue
                stream[offset + pixel * 2] = UInt8(value & 0xFF)
                stream[offset + pixel * 2 + 1] = UInt8(value >> 8)
            }
        }
        return Data(stream)
    }

    /// Delay in 2 ms units, clamped to 30–500 ms.
    public static func delayByte(milliseconds: Int) -> UInt8 {
        let clamped = normalizedDelayMilliseconds(milliseconds)
        return UInt8(clamping: Int((Double(clamped) / 2).rounded()))
    }

    static func drawRect(imageWidth: Int, imageHeight: Int, fit: FitMode) -> CGRect {
        drawRect(imageWidth: imageWidth, imageHeight: imageHeight, fit: fit, crop: .identity)
    }

    static func drawRect(imageWidth: Int, imageHeight: Int, fit: FitMode, crop: CropTransform) -> CGRect {
        let target = CGSize(width: width, height: height)
        // Stretch always fills the screen exactly: crop is documented as ignored.
        guard fit != .stretch, imageWidth > 0, imageHeight > 0 else { return CGRect(origin: .zero, size: target) }
        let scaleX = target.width / CGFloat(imageWidth)
        let scaleY = target.height / CGFloat(imageHeight)
        let scale = fit == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        let fittedSize = CGSize(width: CGFloat(imageWidth) * scale, height: CGFloat(imageHeight) * scale)
        let fittedOrigin = CGPoint(x: (target.width - fittedSize.width) / 2, y: (target.height - fittedSize.height) / 2)
        let crop = crop.clamped
        guard !crop.isIdentity else { return CGRect(origin: fittedOrigin, size: fittedSize) }
        let scaledSize = CGSize(width: fittedSize.width * crop.zoom, height: fittedSize.height * crop.zoom)
        // Pan travel per axis: half the overflow past the screen, so the
        // scaled image can slide to either edge but never past it.
        let travelX = max(0, (scaledSize.width - target.width) / 2)
        let travelY = max(0, (scaledSize.height - target.height) / 2)
        let centre = CGPoint(x: fittedOrigin.x + fittedSize.width / 2, y: fittedOrigin.y + fittedSize.height / 2)
        return CGRect(
            x: centre.x - scaledSize.width / 2 + crop.panX * travelX,
            y: centre.y - scaledSize.height / 2 + crop.panY * travelY,
            width: scaledSize.width,
            height: scaledSize.height
        )
    }

    private static func delay(source: CGImageSource, index: Int) -> Int {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 100 }
        let dictionaries = [kCGImagePropertyGIFDictionary, kCGImagePropertyPNGDictionary, kCGImagePropertyWebPDictionary]
        for key in dictionaries {
            guard let dictionary = properties[key] as? [CFString: Any] else { continue }
            let unclamped = (dictionary[kCGImagePropertyGIFUnclampedDelayTime] ?? dictionary[kCGImagePropertyAPNGUnclampedDelayTime] ?? dictionary[kCGImagePropertyWebPUnclampedDelayTime]) as? Double
            let clamped = (dictionary[kCGImagePropertyGIFDelayTime] ?? dictionary[kCGImagePropertyAPNGDelayTime] ?? dictionary[kCGImagePropertyWebPDelayTime]) as? Double
            if let seconds = unclamped ?? clamped, seconds > 0 {
                return Int((seconds * 1000).rounded())
            }
        }
        return 100
    }

    private static func makeContext() -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func render(_ image: CGImage, into pixels: inout [UInt8]) {
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
}
