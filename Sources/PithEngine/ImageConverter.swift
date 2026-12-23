import Foundation
import PithCore
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import CoreImage

public struct ImageConverter: Sendable {
    public init() {}

    public func convert(_ input: URL, to format: Format, output: URL, options: ImageOptions = .init(), progress: ProgressHandler? = nil) async throws {
        try await offThread {
            try writeUnlessCancelled(to: output) { temp in
                try self.convertSync(input, to: format, output: temp, options: options, progress: progress)
            }
        }
    }

    public func rewrite(_ input: URL, output: URL, options: ImageOptions, progress: ProgressHandler? = nil) async throws {
        try await offThread {
            let format = try self.rewriteFormat(of: input)
            try writeUnlessCancelled(to: output) { temp in
                try self.convertSync(input, to: format, output: temp, options: options, progress: progress)
            }
        }
    }

    /// The format `rewrite` saves a picture in: the one its data is in, whatever the file is called.
    func rewriteFormat(of input: URL) throws -> Format {
        let source = try openSource(input)
        return formatOf(source) ?? .png
    }

    public func pixelSize(of input: URL) throws -> CGSize {
        let source = try openSource(input)
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw ConvertError.unreadable(input.lastPathComponent)
        }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        guard w.isFinite, h.isFinite, w > 0, h > 0 else {
            throw ConvertError.unreadable(input.lastPathComponent)
        }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if orientation >= 5 && orientation <= 8 {
            return CGSize(width: h, height: w)
        }
        return CGSize(width: w, height: h)
    }

    public func hasLocation(_ input: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return false
        }
        return props[kCGImagePropertyGPSDictionary] != nil
    }

    // MARK: - Core

    private func openSource(_ input: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ConvertError.unreadable(input.lastPathComponent)
        }
        return source
    }

    private func formatOf(_ source: CGImageSource) -> Format? {
        guard let type = CGImageSourceGetType(source) as String?, let ut = UTType(type) else { return nil }
        // HEIF is the container HEIC uses, and HEIC is what can be written back.
        return Format.detect(utType: ut) ?? (ut.conforms(to: .heif) ? .heic : nil)
    }

    private func convertSync(_ input: URL, to format: Format, output: URL, options: ImageOptions, progress: ProgressHandler?) throws {
        let isImage = format.kind == .image
        guard isImage || format == .pdf else {
            throw ConvertError.unsupported("This phone can't make \(format.displayName) files.")
        }
        if isImage && !Engine.capabilities.writable.contains(format) {
            throw ConvertError.unsupported("This phone can't make \(format.displayName) files.")
        }

        let source = try openSource(input)
        let sourceFormat = formatOf(source)
        let isRaw = sourceFormat == .raw

        // Animated GIF to GIF keeps frames.
        if format == .gif, sourceFormat == .gif, options.maxPixelSize == nil {
            try writeAnimatedGIF(source, output: output, options: options, progress: progress)
            return
        }

        let image = try decode(source, input: input, options: options, isRaw: isRaw)
        progress?(0.6)

        if format == .pdf {
            try writePDF(image, output: output)
            progress?(1)
            return
        }

        if let target = options.targetBytes, target > 0, format == .jpeg || format == .heic {
            try writeImage(image, source: source, input: input, format: format, output: output, options: options, target: target, isRaw: isRaw)
        } else {
            let flattened = flattenIfNeeded(image, format: format)
            try writeImage(flattened, source: source, format: format, output: output, options: options)
        }
        progress?(1)
    }

    /// Writes the best-looking picture found that is no bigger than `target` bytes: the highest quality
    /// that fits, scaling the picture down when even low quality is too big.
    private func writeImage(_ image: CGImage, source: CGImageSource, input: URL, format: Format, output: URL, options: ImageOptions, target: Int, isRaw: Bool) throws {
        let lowest = 0.3
        var image = image
        var smallest = Data()
        for _ in 0..<12 {
            let flattened = flattenIfNeeded(image, format: format)
            func encoded(_ quality: Double) throws -> Data {
                var attempt = options
                attempt.quality = quality
                let data = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
                    throw ConvertError.failed("couldn't write \(format.displayName)")
                }
                try add(flattened, from: source, to: dest, format: format, options: attempt)
                return data as Data
            }

            smallest = try encoded(lowest)
            if smallest.count <= target {
                var low = lowest
                var high = max(options.quality, lowest)
                var best = try encoded(high)
                if best.count > target {
                    best = smallest
                    for _ in 0..<6 {
                        let middle = (low + high) / 2
                        let data = try encoded(middle)
                        if data.count <= target {
                            best = data
                            low = middle
                        } else {
                            high = middle
                        }
                    }
                }
                try save(best, to: output, format: format)
                return
            }

            let longest = max(image.width, image.height)
            if longest <= 64 { break }
            let scale = min(0.9, (Double(target) / Double(smallest.count)).squareRoot())
            var smaller = options
            smaller.maxPixelSize = max(64, Int(Double(longest) * scale))
            image = try decode(source, input: input, options: smaller, isRaw: isRaw)
        }
        try save(smallest, to: output, format: format)
    }

    private func save(_ data: Data, to output: URL, format: Format) throws {
        do {
            try data.write(to: output, options: .atomic)
        } catch {
            throw ConvertError.failed("couldn't write \(format.displayName)")
        }
    }

    private func decode(_ source: CGImageSource, input: URL, options: ImageOptions, isRaw: Bool) throws -> CGImage {
        if isRaw {
            guard let filter = CIRAWFilter(imageURL: input) else {
                throw ConvertError.unreadable(input.lastPathComponent)
            }
            let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
            guard let ci = filter.outputImage,
                  let cg = context.createCGImage(ci, from: ci.extent) else {
                throw ConvertError.unreadable(input.lastPathComponent)
            }
            return try applyMaxSize(cg, options: options)
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        var maxPixel = max(w, h)
        if let limit = options.maxPixelSize, limit > 0, limit < maxPixel {
            maxPixel = limit
        }
        if maxPixel <= 0 { maxPixel = 4096 }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw ConvertError.unreadable(input.lastPathComponent)
        }
        return image
    }

    private func applyMaxSize(_ image: CGImage, options: ImageOptions) throws -> CGImage {
        guard let limit = options.maxPixelSize, limit > 0 else { return image }
        let w = image.width, h = image.height
        let longest = max(w, h)
        guard longest > limit else { return image }
        let scale = Double(limit) / Double(longest)
        let nw = max(1, Int((Double(w) * scale).rounded()))
        let nh = max(1, Int((Double(h) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ConvertError.failed("couldn't resize the image")
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        guard let out = ctx.makeImage() else {
            throw ConvertError.failed("couldn't resize the image")
        }
        return out
    }

    private func flattenIfNeeded(_ image: CGImage, format: Format) -> CGImage {
        guard format == .jpeg || format == .bmp else { return image }
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return image
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private func writeImage(_ image: CGImage, source: CGImageSource, format: Format, output: URL, options: ImageOptions) throws {
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ConvertError.failed("couldn't write \(format.displayName)")
        }
        try add(image, from: source, to: dest, format: format, options: options)
    }

    private func add(_ image: CGImage, from source: CGImageSource, to dest: CGImageDestination, format: Format, options: ImageOptions) throws {
        var props: [CFString: Any] = [:]
        if options.keepMetadata {
            if let src = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                props = src
            }
        }
        props[kCGImagePropertyOrientation] = 1
        if format == .jpeg || format == .heic || format == .webp {
            let q = options.quality.isFinite ? min(max(options.quality, 0.05), 1) : 0.85
            props[kCGImageDestinationLossyCompressionQuality] = q
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ConvertError.failed("couldn't write \(format.displayName)")
        }
    }

    private func writeAnimatedGIF(_ source: CGImageSource, output: URL, options: ImageOptions, progress: ProgressHandler?) throws {
        let count = CGImageSourceGetCount(source)
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw ConvertError.failed("couldn't write GIF")
        }
        let gifProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(dest, gifProps as CFDictionary)
        for i in 0..<count {
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any] ?? [:]
            var frameProps: [CFString: Any] = [:]
            if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                frameProps[kCGImagePropertyGIFDictionary] = gif
            }
            if let image = CGImageSourceCreateImageAtIndex(source, i, nil) {
                CGImageDestinationAddImage(dest, image, frameProps as CFDictionary)
            }
            progress?(Double(i + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(dest) else {
            throw ConvertError.failed("couldn't write GIF")
        }
    }

    private func writePDF(_ image: CGImage, output: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let consumer = CGDataConsumer(url: output as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ConvertError.failed("couldn't write PDF")
        }
        ctx.beginPDFPage(nil)
        ctx.draw(image, in: mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
    }
}
