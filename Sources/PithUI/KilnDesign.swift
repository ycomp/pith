import SwiftUI
import CoreGraphics
import CoreImage
import PithCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Colour

/// A plain sRGB colour, kept as components so the palette is cheap to cache and compare.
struct KilnRGB: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = max(0, min(1, r))
        self.g = max(0, min(1, g))
        self.b = max(0, min(1, b))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    func mixed(with other: KilnRGB, aWeight: Double, bWeight: Double) -> KilnRGB {
        let total = max(aWeight + bWeight, 0.0001)
        return KilnRGB(
            (r * aWeight + other.r * bWeight) / total,
            (g * aWeight + other.g * bWeight) / total,
            (b * aWeight + other.b * bWeight) / total
        )
    }

    /// Hue, saturation, brightness.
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

    static func hsv(h: Double, s: Double, v: Double) -> KilnRGB {
        let hh = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
        let sector = Int(hh * 6) % 6
        let f = hh * 6 - Double(Int(hh * 6))
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)
        switch sector {
        case 0: return KilnRGB(v, t, p)
        case 1: return KilnRGB(q, v, p)
        case 2: return KilnRGB(p, v, t)
        case 3: return KilnRGB(p, q, v)
        case 4: return KilnRGB(t, p, v)
        default: return KilnRGB(v, p, q)
        }
    }
}

/// The two colours the hero glow is built from.
struct KilnGlowColors: Equatable, Sendable {
    var a: KilnRGB
    var b: KilnRGB
    /// True when the file had no thumbnail or the palette was too pale to use.
    var neutral: Bool
    /// Multiplier for the caller's glow strength. Weak for neutral stand-ins.
    var intensity: Double = 1

    static let warm = KilnGlowColors(
        a: KilnRGB(1, 0.478, 0.239),      // #FF7A3D
        b: KilnRGB(1, 0.310, 0.420),      // #FF4F6B
        neutral: true,
        intensity: 0.5
    )

    /// Very weak warm neutral for white pages and grey pictures, so they don't bloom white.
    static let pale = KilnGlowColors(
        a: KilnRGB(0xC9 / 255.0, 0xB8 / 255.0, 0xA6 / 255.0),   // #C9B8A6
        b: KilnRGB(0xC9 / 255.0, 0xB8 / 255.0, 0xA6 / 255.0),
        neutral: true,
        intensity: 0.35
    )

    /// 2:1 mix of the file's colours, for the outer bloom.
    var bloomColor: KilnRGB { a.mixed(with: b, aWeight: 2, bWeight: 1) }

    var gradient: LinearGradient {
        LinearGradient(colors: [a.color, b.color], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Averages the top and bottom halves of a small thumbnail, once per URL.
@MainActor
final class KilnPaletteStore {
    static let shared = KilnPaletteStore()

    private var cache: [String: KilnGlowColors] = [:]
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    func colors(for url: URL, kind: FileKind) async -> KilnGlowColors {
        let key = url.path
        if let cached = cache[key] { return cached }
        let thumbnail = await ThumbnailLoader.load(for: url, kind: kind, maxSize: CGSize(width: 64, height: 64))
        let colors = thumbnail.flatMap { Self.colors(from: $0, context: context) } ?? .warm
        cache[key] = colors
        return colors
    }

    private static func colors(from image: CGImage, context: CIContext) -> KilnGlowColors? {
        guard let top = average(image, topHalf: true, context: context),
              let bottom = average(image, topHalf: false, context: context) else { return nil }
        // A white document page or a grey picture would otherwise bloom as a white halo.
        if isPale(top) && isPale(bottom) { return .pale }
        // The halves are equal in area, so their mix is the picture's average colour.
        // Use perceptual luminance: Core Image averages in linear light, which makes a
        // dark frame like Coast drive read slightly brighter than it looks.
        let mid = top.mixed(with: bottom, aWeight: 1, bWeight: 1)
        let dark = luminance(mid) < 0.25
        return KilnGlowColors(a: boost(top, dark: dark), b: boost(bottom, dark: dark), neutral: false)
    }

    private static func luminance(_ color: KilnRGB) -> Double {
        0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
    }

    /// Near-white or near-grey: the sampled colour has little hue and no punch.
    private static func isPale(_ color: KilnRGB) -> Bool {
        let (_, saturation, brightness) = color.hsb
        return saturation < 0.15 || brightness > 0.85
    }

    private static func average(_ image: CGImage, topHalf: Bool, context: CIContext) -> KilnRGB? {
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
        return KilnRGB(Double(bitmap[0]) / 255, Double(bitmap[1]) / 255, Double(bitmap[2]) / 255)
    }

    /// Pushes saturation up and keeps the glow from disappearing on dark pictures.
    /// Dark pictures get a brighter floor so their light still reads on the dark table.
    private static func boost(_ color: KilnRGB, dark: Bool) -> KilnRGB {
        let (h, s, v) = color.hsb
        let saturated = min(1, s * 1.55 + 0.10)
        let floor = dark ? 0.55 : 0.36
        let bright = min(1, max(v * 1.12, floor))
        return .hsv(h: h, s: saturated, v: bright)
    }
}

// MARK: - Inner shadow

/// A quiet inner shadow, top-weighted, for the Home well.
struct KilnInnerShadow: View {
    let radius: CGFloat
    var color: Color = .black.opacity(0.8)

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
            context.drawLayer { layer in
                layer.clip(to: path)
                layer.addFilter(.blur(radius: 14))
                layer.translateBy(x: 0, y: 2)
                layer.fill(
                    path.strokedPath(StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round)),
                    with: .color(color)
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Hero

/// The open file's picture: its own blurred copy behind, a rim, an outer bloom.
struct KilnHeroView: View {
    let image: CGImage?
    let kind: FileKind
    let colors: KilnGlowColors
    let strength: Double
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 28

    @Environment(\.colorScheme) private var scheme

    private var effectiveStrength: Double {
        var value = strength * colors.intensity
        if scheme == .light { value *= 0.6 }
        return value
    }

    private var bloom: Color {
        colors.bloomColor.color.opacity(0.35 * effectiveStrength)
    }

    var body: some View {
        ZStack {
            blurredCopy
            face
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private var blurredCopy: some View {
        let w = width * 1.15
        let h = height * 1.15
        return Group {
            if let image, !colors.neutral {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: w / 4, height: h / 4)
                    .clipped()
                    .blur(radius: 15)
                    .scaleEffect(4)
                    .saturation(1.6)
            } else if colors.neutral {
                // Pale and missing thumbnails glow from the palette, never from a white page.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(colors.gradient)
                    .frame(width: w / 4, height: h / 4)
                    .blur(radius: 15)
                    .scaleEffect(4)
            }
        }
        .frame(width: w, height: h)
        .opacity(0.55 * effectiveStrength)
        .allowsHitTesting(false)
    }

    private var face: some View {
        Group {
            if let image {
                // A page is shown whole on its white sheet; pictures fill the card.
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: kind == .pdf ? .fit : .fill)
                    .frame(width: width, height: height)
                    .background(kind == .pdf ? Color.white : Color.clear)
            } else {
                colors.gradient
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: width * 0.13, weight: .light))
                            .foregroundStyle(.white.opacity(0.34))
                    }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: bloom, radius: 80, x: 0, y: 0)
        .shadow(color: bloom, radius: 30, x: 0, y: 0)
    }

    private var symbol: String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .subtitles: return "captions.bubble"
        case .other: return "doc"
        }
    }
}

/// The soft pool of the hero's colour on the table just below it.
struct KilnHeroTint: View {
    let colors: KilnGlowColors
    let strength: Double

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let effective = strength * colors.intensity * (scheme == .light ? 0.6 : 1)
        EllipticalGradient(
            gradient: Gradient(stops: [
                .init(color: colors.a.color.opacity(0.10 * effective), location: 0),
                .init(color: colors.a.color.opacity(0), location: 0.70)
            ]),
            center: UnitPoint(x: 0.5, y: 0.22),
            startRadiusFraction: 0,
            endRadiusFraction: 1
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Dial

/// The sliding format dial.
struct KilnDial: View {
    let labels: [String]
    let position: CGFloat
    let onSelect: (Int) -> Void

    // Scales with Dynamic Type, capped so the neighbours stay readable at accessibility sizes.
    @ScaledMetric(relativeTo: .largeTitle) private var scaledCenter: CGFloat = 34
    @ScaledMetric(relativeTo: .title3) private var scaledSide: CGFloat = 22
    private var centerSize: CGFloat { min(scaledCenter, 42) }
    private var sideSize: CGFloat { min(scaledSide, 24) }

    private let gap: CGFloat = 28
    private let rowHeight: CGFloat = 60

    var body: some View {
        GeometryReader { geo in
            let layout = DialLayout(
                labels: labels,
                position: position,
                width: geo.size.width,
                centerSize: centerSize,
                sideSize: sideSize,
                gap: gap
            )
            ZStack(alignment: .topLeading) {
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    let d = CGFloat(index) - position
                    let size = layout.size(at: index)
                    let weight: Font.Weight = abs(d) < 0.5 ? .bold : .semibold
                    Button {
                        onSelect(index)
                    } label: {
                        Text(label)
                            .font(.system(size: size, weight: weight))
                            .tracking(abs(d) < 0.5 ? -0.5 : 0)
                            .foregroundStyle(Pith.Color.ink)
                            .fixedSize()
                            .frame(width: layout.widths[index], height: rowHeight)
                    }
                    .buttonStyle(.plain)
                    .opacity(layout.opacity(at: index))
                    .allowsHitTesting(abs(d) < 2.4)
                    .position(x: layout.x(at: index), y: rowHeight / 2)
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(index == Int(position.rounded()) ? .isSelected : [])
                    .accessibilityHidden(abs(d) > 2.5)
                }

                Circle()
                    .fill(Pith.Color.accent)
                    .frame(width: 6, height: 6)
                    .position(x: geo.size.width / 2, y: 54.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: rowHeight)
        .mask(edgeMask)
        .contentShape(Rectangle())
        .gesture(swipe)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Output format")
    }

    private var edgeMask: some View {
        GeometryReader { geo in
            let fraction = min(0.45, 48 / max(geo.size.width, 1))
            Rectangle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: fraction),
                            .init(color: .black, location: 1 - fraction),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onEnded { value in
                let current = Int(position.rounded())
                if value.translation.width <= -24 {
                    onSelect(min(labels.count - 1, current + 1))
                } else if value.translation.width >= 24 {
                    onSelect(max(0, current - 1))
                }
            }
    }

    private struct DialLayout {
        let labels: [String]
        let position: CGFloat
        let width: CGFloat
        let centerSize: CGFloat
        let sideSize: CGFloat
        let gap: CGFloat
        let widths: [CGFloat]
        let centers: [CGFloat]

        init(labels: [String], position: CGFloat, width: CGFloat, centerSize: CGFloat, sideSize: CGFloat, gap: CGFloat) {
            self.labels = labels
            self.position = position
            self.width = width
            self.centerSize = centerSize
            self.sideSize = sideSize
            self.gap = gap
            guard !labels.isEmpty else {
                widths = []
                centers = []
                return
            }

            let count = labels.count
            let lo = max(0, min(count - 1, Int(floor(position))))
            let hi = max(lo, min(count - 1, Int(ceil(position))))
            let t = position - CGFloat(lo)

            func size(_ index: Int) -> CGFloat {
                let distance = abs(CGFloat(index) - position)
                if distance >= 1 { return sideSize }
                return centerSize + (sideSize - centerSize) * distance
            }

            let widths = labels.indices.map { index in
                let weight: Font.Weight = abs(CGFloat(index) - position) < 0.5 ? .bold : .semibold
                return KilnTextMeasure.width(labels[index], size: size(index), weight: weight)
            }
            var centers = [CGFloat](repeating: 0, count: count)
            centers[lo] = 0
            if lo + 1 < count {
                for i in (lo + 1)..<count {
                    centers[i] = centers[i - 1] + widths[i - 1] / 2 + gap + widths[i] / 2
                }
            }
            if lo > 0 {
                for i in stride(from: lo - 1, through: 0, by: -1) {
                    centers[i] = centers[i + 1] - widths[i + 1] / 2 - gap - widths[i] / 2
                }
            }
            let focus = t * (widths[lo] / 2 + gap + widths[hi] / 2)
            self.widths = widths
            self.centers = centers.map { $0 - focus }
        }

        func size(at index: Int) -> CGFloat {
            let distance = abs(CGFloat(index) - position)
            if distance >= 1 { return sideSize }
            return centerSize + (sideSize - centerSize) * distance
        }

        func x(at index: Int) -> CGFloat {
            guard centers.indices.contains(index) else { return width / 2 }
            return width / 2 + centers[index]
        }

        func opacity(at index: Int) -> Double {
            let d = abs(CGFloat(index) - position)
            switch d {
            case ..<1: return 1 - 0.6 * Double(d)
            case ..<2: return 0.4 - 0.25 * Double(d - 1)
            case ..<3: return 0.15 - 0.15 * Double(d - 2)
            default: return 0
            }
        }
    }
}

enum KilnTextMeasure {
    static func width(_ text: String, size: CGFloat, weight: Font.Weight) -> CGFloat {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
        return (text as NSString).size(withAttributes: [.font: font]).width
        #else
        let font = NSFont.systemFont(ofSize: size, weight: nsWeight(weight))
        return (text as NSString).size(withAttributes: [.font: font]).width
        #endif
    }

    #if canImport(UIKit)
    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #else
    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #endif
}
