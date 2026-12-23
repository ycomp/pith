import SwiftUI
import CoreGraphics
import CoreImage
import ImageIO
import AVFoundation
import PDFKit
import PithCore
import PithEngine

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Colour

/// A plain sRGB colour, kept as components so the thumbnail glow is cheap to cache.
struct PareRGB: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = max(0, min(1, r))
        self.g = max(0, min(1, g))
        self.b = max(0, min(1, b))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    func mixed(with other: PareRGB, aWeight: Double, bWeight: Double) -> PareRGB {
        let total = max(aWeight + bWeight, 0.0001)
        return PareRGB(
            (r * aWeight + other.r * bWeight) / total,
            (g * aWeight + other.g * bWeight) / total,
            (b * aWeight + other.b * bWeight) / total
        )
    }

    var hsb: (h: Double, s: Double, v: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC
        var h = 0.0
        if delta > 0.0001 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                h = (b - r) / delta + 2
            } else {
                h = (r - g) / delta + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        let s = maxC <= 0.0001 ? 0 : delta / maxC
        return (h, s, maxC)
    }

    static func hsv(h: Double, s: Double, v: Double) -> PareRGB {
        let hh = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
        let sector = Int(hh * 6) % 6
        let f = hh * 6 - Double(Int(hh * 6))
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)
        switch sector {
        case 0: return PareRGB(v, t, p)
        case 1: return PareRGB(q, v, p)
        case 2: return PareRGB(p, v, t)
        case 3: return PareRGB(p, q, v)
        case 4: return PareRGB(t, p, v)
        default: return PareRGB(v, p, q)
        }
    }
}

/// The two colours the thumbnail glow is built from.
struct PareGlowColors: Equatable, Sendable {
    var a: PareRGB
    var b: PareRGB
    /// True when the file had no thumbnail or the palette was too pale to use.
    var neutral: Bool
    /// Multiplier for the caller's strength. Weak for neutral stand-ins.
    var intensity: Double = 1

    static let warm = PareGlowColors(
        a: PareRGB(1, 0.478, 0.239),      // #FF7A3D
        b: PareRGB(1, 0.310, 0.420),      // #FF4F6B
        neutral: true,
        intensity: 0.5
    )

    /// Very weak neutral for white pages, so a PDF never blooms a white halo.
    static let pale = PareGlowColors(
        a: PareRGB(0xC9 / 255.0, 0xB8 / 255.0, 0xA6 / 255.0),
        b: PareRGB(0xC9 / 255.0, 0xB8 / 255.0, 0xA6 / 255.0),
        neutral: true,
        intensity: 0.35
    )

    /// 2:1 mix of the file's colours, for the outer bloom.
    var bloomColor: PareRGB { a.mixed(with: b, aWeight: 2, bWeight: 1) }

    var gradient: LinearGradient {
        LinearGradient(colors: [a.color, b.color], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Averages the top and bottom halves of a small thumbnail, once per URL.
@MainActor
final class ParePaletteStore {
    static let shared = ParePaletteStore()

    private var cache: [String: PareGlowColors] = [:]
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    func colors(for url: URL, kind: FileKind) async -> PareGlowColors {
        let key = url.path
        if let cached = cache[key] { return cached }
        let thumbnail = await PareThumbnails.load(for: url, kind: kind, maxSize: CGSize(width: 64, height: 64))
        let colors = thumbnail.flatMap { Self.colors(from: $0, context: context) } ?? .warm
        cache[key] = colors
        return colors
    }

    private static func colors(from image: CGImage, context: CIContext) -> PareGlowColors? {
        guard let top = average(image, topHalf: true, context: context),
              let bottom = average(image, topHalf: false, context: context) else { return nil }
        if isPale(top) && isPale(bottom) { return .pale }
        let mid = top.mixed(with: bottom, aWeight: 1, bWeight: 1)
        let dark = luminance(mid) < 0.25
        return PareGlowColors(a: boost(top, dark: dark), b: boost(bottom, dark: dark), neutral: false)
    }

    private static func luminance(_ color: PareRGB) -> Double {
        0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
    }

    private static func isPale(_ color: PareRGB) -> Bool {
        let (_, saturation, brightness) = color.hsb
        return saturation < 0.15 || brightness > 0.85
    }

    private static func average(_ image: CGImage, topHalf: Bool, context: CIContext) -> PareRGB? {
        let ci = CIImage(cgImage: image)
        let extent = ci.extent
        guard extent.width > 1, extent.height > 1 else { return nil }
        let half = CGRect(
            x: extent.minX,
            y: topHalf ? extent.minY + extent.height / 2 : extent.minY,
            width: extent.width,
            height: extent.height / 2
        ).integral
        guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(ci.cropped(to: half), forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: half), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return nil }
        var bitmap = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        context.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: space
        )
        return PareRGB(Double(bitmap[0]) / 255, Double(bitmap[1]) / 255, Double(bitmap[2]) / 255)
    }

    /// Pushes saturation up and keeps dark pictures from losing their light.
    private static func boost(_ color: PareRGB, dark: Bool) -> PareRGB {
        let (h, s, v) = color.hsb
        let saturated = min(1, s * 1.55 + 0.10)
        let floor = dark ? 0.55 : 0.36
        let bright = min(1, max(v * 1.12, floor))
        return .hsv(h: h, s: saturated, v: bright)
    }
}

// MARK: - Thumbnails

/// Loads a thumbnail image for a file, cached by URL and pixel size.
enum PareThumbnails {
    nonisolated(unsafe) private static let cache: NSCache<NSString, PareImageBox> = {
        let cache = NSCache<NSString, PareImageBox>()
        cache.countLimit = 120
        return cache
    }()

    private static func key(_ url: URL, _ maxSize: CGSize) -> NSString {
        "\(url.path)|\(Int(maxSize.width))x\(Int(maxSize.height))" as NSString
    }

    static func image(for url: URL, kind: FileKind, maxSize: CGSize) -> CGImage? {
        let key = key(url, maxSize)
        if let box = cache.object(forKey: key) { return box.image }
        guard kind == .image else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(maxSize.width, maxSize.height))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        cache.setObject(PareImageBox(image), forKey: key)
        return image
    }

    static func load(for url: URL, kind: FileKind, maxSize: CGSize) async -> CGImage? {
        if let image = image(for: url, kind: kind, maxSize: maxSize) { return image }
        switch kind {
        case .video:
            return await videoImage(for: url, maxSize: maxSize)
        case .pdf:
            return await pdfImage(for: url, maxSize: maxSize)
        case .image, .audio, .subtitles, .other:
            return nil
        }
    }

    private static func videoImage(for url: URL, maxSize: CGSize) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if maxSize.width.isFinite, maxSize.height.isFinite, maxSize.width > 0, maxSize.height > 0 {
            generator.maximumSize = maxSize
        }
        var start = 0.5
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds < 0.5 {
            start = 0
        }
        var image: CGImage?
        if let result = try? await generator.image(at: CMTime(seconds: start, preferredTimescale: 600)) {
            image = result.image
        } else if start != 0, let result = try? await generator.image(at: .zero) {
            image = result.image
        }
        if let image {
            cache.setObject(PareImageBox(image), forKey: key(url, maxSize))
        }
        return image
    }

    private static func pdfImage(for url: URL, maxSize: CGSize) async -> CGImage? {
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let size = CGSize(width: max(maxSize.width, 1), height: max(maxSize.height, 1))
        #if canImport(UIKit)
        guard let image = page.thumbnail(of: size, for: page.shownBox).cgImage else { return nil }
        #else
        let thumbnail = page.thumbnail(of: size, for: page.shownBox)
        var rect = CGRect(origin: .zero, size: thumbnail.size)
        guard let image = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        #endif
        cache.setObject(PareImageBox(image), forKey: key(url, maxSize))
        return image
    }
}

final class PareImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
