import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Code-drawn sample pictures for the empty state, the demo and recordings.
/// A canyon at sunrise with film grain, so file sizes behave like a real photo,
/// a white document PDF, and a dusk drive clip for the video demo.
enum PithSamples {
    struct Palette {
        var skyTop: (CGFloat, CGFloat, CGFloat)
        var skyBottom: (CGFloat, CGFloat, CGFloat)
        var sun: (CGFloat, CGFloat, CGFloat)
        var far: (CGFloat, CGFloat, CGFloat)
        var near: (CGFloat, CGFloat, CGFloat)
        var water: (CGFloat, CGFloat, CGFloat)
    }

    static let sunrise = Palette(skyTop: (0.36, 0.42, 0.62), skyBottom: (0.99, 0.74, 0.52), sun: (1.0, 0.93, 0.78),
                                 far: (0.62, 0.36, 0.30), near: (0.30, 0.17, 0.13), water: (0.48, 0.42, 0.50))

    private static func color(_ c: (CGFloat, CGFloat, CGFloat), _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: a)
    }

    static func scene(width: Int, height: Int, palette: Palette = sunrise, grain: Bool = true) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        // CoreGraphics origin is bottom-left.
        let horizon = h * 0.42
        if let sky = CGGradient(colorsSpace: space, colors: [color(palette.skyBottom), color(palette.skyTop)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Sun with a soft glow.
        let sunCenter = CGPoint(x: w * 0.62, y: horizon + h * 0.14)
        if let glow = CGGradient(colorsSpace: space, colors: [color(palette.sun, 0.9), color(palette.sun, 0)] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(glow, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter, endRadius: h * 0.32, options: [])
        }
        ctx.setFillColor(color(palette.sun))
        ctx.fillEllipse(in: CGRect(x: sunCenter.x - h * 0.05, y: sunCenter.y - h * 0.05, width: h * 0.1, height: h * 0.1))

        func ridge(_ points: [(CGFloat, CGFloat)], fill: CGColor) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0, y: horizon))
            for (x, y) in points { ctx.addLine(to: CGPoint(x: w * x, y: horizon + h * y)) }
            ctx.addLine(to: CGPoint(x: w, y: horizon))
            ctx.closePath()
            ctx.setFillColor(fill)
            ctx.fillPath()
        }
        // Far mesas, then near cliffs.
        ridge([(0, 0.10), (0.12, 0.12), (0.14, 0.20), (0.30, 0.21), (0.32, 0.13), (0.55, 0.11), (0.58, 0.17), (0.74, 0.18), (0.76, 0.09), (1, 0.12)], fill: color(palette.far))
        ridge([(0, 0.06), (0.08, 0.07), (0.10, 0.15), (0.22, 0.16), (0.24, 0.05), (0.70, 0.03), (0.84, 0.05), (0.86, 0.12), (1, 0.13)], fill: color(palette.near))

        // Lake below the horizon, with a darker band and a sun streak.
        if let lake = CGGradient(colorsSpace: space, colors: [color(palette.near), color(palette.water)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(lake, start: .zero, end: CGPoint(x: 0, y: horizon), options: [])
        }
        ctx.setFillColor(color(palette.sun, 0.35))
        for i in 0..<14 {
            let y = horizon - CGFloat(i + 1) * h * 0.022
            let half = w * (0.06 - CGFloat(i) * 0.0035)
            ctx.fill(CGRect(x: sunCenter.x - half, y: y, width: half * 2, height: h * 0.006))
        }

        guard let base = ctx.makeImage() else { return nil }
        guard grain else { return base }

        // Film grain: monochrome noise blended softly, so the image compresses like a camera photo.
        let ci = CIImage(cgImage: base)
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?.cropped(to: ci.extent),
              let mono = CIFilter(name: "CIColorMatrix", parameters: [
                kCIInputImageKey: noise,
                "inputRVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
                "inputGVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
                "inputBVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.07)
              ])?.outputImage,
              let blended = CIFilter(name: "CISourceOverCompositing", parameters: [kCIInputImageKey: mono, kCIInputBackgroundImageKey: ci])?.outputImage
        else { return base }
        return CIContext(options: [.workingColorSpace: space]).createCGImage(blended, from: ci.extent) ?? base
    }

    static func encode(_ image: CGImage, as type: UTType, quality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// The sample the empty state and the demo import: a PNG export of a photo, the case where JPEG saves the most.
    static func samplePNG() -> Data? {
        guard let image = scene(width: 2400, height: 1800) else { return nil }
        return encode(image, as: .png)
    }

    // MARK: Demo files with content

    /// A single-page document PDF, so the demo's document recent has a real thumbnail.
    /// It is a plain white page with text lines, not a picture, so the tile reads as a document.
    @discardableResult
    static func pdf(to url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        ctx.beginPDFPage(nil)
        let w = box.width, h = box.height
        ctx.setFillColor(color((1, 1, 1)))
        ctx.fill(box)

        let ink: (CGFloat, CGFloat, CGFloat) = (0.12, 0.12, 0.13)
        let body: (CGFloat, CGFloat, CGFloat) = (0.42, 0.42, 0.44)
        let faint: (CGFloat, CGFloat, CGFloat) = (0.62, 0.62, 0.64)
        let margin: CGFloat = 64

        // Heading and a short subline.
        ctx.setFillColor(color(ink))
        ctx.fill(CGRect(x: margin, y: h - 104, width: 236, height: 15))
        ctx.setFillColor(color(faint))
        ctx.fill(CGRect(x: margin, y: h - 130, width: 132, height: 7))

        // Three short sections of text: a darker heading, then body lines of varied length.
        let widths: [CGFloat] = [
            0.86, 0.80, 0.84, 0.62, 0.45,
            0.78, 0.84, 0.82, 0.70, 0.52,
            0.83, 0.74, 0.86, 0.58, 0.38
        ]
        var y = h - 180
        for (index, fraction) in widths.enumerated() {
            if index % 5 == 0 {
                if index > 0 { y -= 20 }
                ctx.setFillColor(color(ink))
                ctx.fill(CGRect(x: margin, y: y, width: (w - margin * 2) * 0.42, height: 8))
            } else {
                ctx.setFillColor(color(body))
                ctx.fill(CGRect(x: margin, y: y, width: (w - margin * 2) * fraction, height: 6))
            }
            y -= 19
        }

        // A signature rule near the foot of the page.
        ctx.setStrokeColor(color(faint))
        ctx.setLineWidth(1.2)
        ctx.move(to: CGPoint(x: margin, y: 96))
        ctx.addLine(to: CGPoint(x: margin + 210, y: 96))
        ctx.strokePath()

        ctx.endPDFPage()
        ctx.closePDF()
        return true
    }

    // MARK: Coast drive

    /// The dusk drive clip's colours.
    private static let driveSkyTop: (CGFloat, CGFloat, CGFloat) = (0.169, 0.227, 0.361)      // #2B3A5C
    private static let driveSkyHorizon: (CGFloat, CGFloat, CGFloat) = (0.788, 0.541, 0.353)  // #C98A5A
    private static let driveHillFar: (CGFloat, CGFloat, CGFloat) = (0.102, 0.133, 0.200)     // #1A2233
    private static let driveHillNear: (CGFloat, CGFloat, CGFloat) = (0.063, 0.082, 0.122)    // #10151F
    private static let driveRoad: (CGFloat, CGFloat, CGFloat) = (0.106, 0.106, 0.118)        // #1B1B1E
    private static let driveDash: (CGFloat, CGFloat, CGFloat) = (0.910, 0.690, 0.290)        // #E8B04A
    private static let driveEdge: (CGFloat, CGFloat, CGFloat) = (0.93, 0.93, 0.91)

    /// One frame of a dusk drive: a warm sky over two dark hill layers, and a road
    /// curving from the lower left to the horizon. `progress` runs 0...1 over the clip:
    /// the camera pushes in from 1.00 to 1.08 and the centre dashes travel toward the viewer.
    static func coastDrive(width: Int, height: Int, progress: Double) -> CGImage? {
        let t = CGFloat(min(max(progress, 0), 1))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        let horizon = h * 0.54

        // Camera push-in around the middle of the frame.
        let zoom = 1 + 0.08 * t
        let anchor = CGPoint(x: w * 0.5, y: h * 0.52)
        ctx.saveGState()
        ctx.translateBy(x: anchor.x, y: anchor.y)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -anchor.x, y: -anchor.y)

        // Sky, cool at the top and warm at the horizon.
        if let sky = CGGradient(colorsSpace: space,
                                colors: [color(driveSkyHorizon), color(driveSkyTop)] as CFArray,
                                locations: [0, 1]) {
            ctx.drawLinearGradient(sky,
                                   start: CGPoint(x: 0, y: horizon),
                                   end: CGPoint(x: 0, y: h),
                                   options: [.drawsAfterEndLocation])
        }

        // Ground below the horizon, a little lighter where it meets the sky.
        if let ground = CGGradient(colorsSpace: space,
                                   colors: [color(driveHillFar), color(driveHillNear)] as CFArray,
                                   locations: [0, 1]) {
            ctx.drawLinearGradient(ground,
                                   start: CGPoint(x: 0, y: horizon),
                                   end: CGPoint(x: 0, y: -h * 0.1),
                                   options: [])
        }

        func hill(_ points: [(CGFloat, CGFloat)], fill: CGColor) {
            // Round the ridge with quadratics through the midpoints, so it reads as hills
            // rather than a sawtooth.
            let ridge = [(CGFloat(0), horizon)]
                + points.map { (x, y) in (w * x, horizon + h * y) }
                + [(w, horizon)]
            ctx.beginPath()
            ctx.move(to: CGPoint(x: ridge[0].0, y: ridge[0].1))
            for index in 1..<(ridge.count - 1) {
                let control = ridge[index]
                let next = ridge[index + 1]
                ctx.addQuadCurve(
                    to: CGPoint(x: (control.0 + next.0) / 2, y: (control.1 + next.1) / 2),
                    control: CGPoint(x: control.0, y: control.1)
                )
            }
            let last = ridge[ridge.count - 1]
            ctx.addLine(to: CGPoint(x: last.0, y: last.1))
            ctx.closePath()
            ctx.setFillColor(fill)
            ctx.fillPath()
        }
        // Two silhouette layers, the nearer one darker and lower.
        hill([(0, 0.055), (0.07, 0.095), (0.15, 0.070), (0.23, 0.120), (0.31, 0.085),
              (0.40, 0.135), (0.49, 0.090), (0.58, 0.120), (0.67, 0.075), (0.76, 0.105),
              (0.86, 0.065), (0.94, 0.095), (1, 0.075)], fill: color(driveHillFar))
        hill([(0, 0.030), (0.09, 0.048), (0.18, 0.018), (0.27, 0.055), (0.37, 0.025),
              (0.44, 0.030), (0.52, 0.012), (0.60, 0.040), (0.70, 0.020), (0.80, 0.045),
              (0.90, 0.015), (1, 0.032)], fill: color(driveHillNear))

        // The road: a point at the horizon widening to the lower left.
        let vanishing = CGPoint(x: w * 0.45, y: horizon)
        let bottomX = w * 0.27
        let maxHalf = w * 0.32
        func point(_ s: CGFloat) -> CGPoint {
            CGPoint(x: vanishing.x + (bottomX - vanishing.x) * pow(s, 2.0),
                    y: horizon * (1 - s))
        }
        func half(_ s: CGFloat) -> CGFloat { maxHalf * pow(s, 1.35) }
        let steps = 140

        func strip(from lower: CGFloat, to upper: CGFloat,
                   inner: (CGFloat) -> CGFloat, outer: (CGFloat) -> CGFloat,
                   fill: CGColor) {
            guard upper > lower else { return }
            ctx.beginPath()
            let first = point(lower)
            ctx.move(to: CGPoint(x: first.x + inner(lower), y: first.y))
            var s = lower + (upper - lower) / CGFloat(steps)
            while s <= upper {
                let p = point(s)
                ctx.addLine(to: CGPoint(x: p.x + inner(s), y: p.y))
                s += (upper - lower) / CGFloat(steps)
            }
            var r = upper
            while r >= lower {
                let p = point(r)
                ctx.addLine(to: CGPoint(x: p.x + outer(r), y: p.y))
                r -= (upper - lower) / CGFloat(steps)
            }
            ctx.closePath()
            ctx.setFillColor(fill)
            ctx.fillPath()
        }

        // Asphalt.
        strip(from: 0, to: 1, inner: { -half($0) }, outer: { half($0) }, fill: color(driveRoad))

        // Thin white edge lines, just inside the asphalt.
        let edgeWidth: (CGFloat) -> CGFloat = { max(0.7, half($0) * 0.014) }
        strip(from: 0, to: 1,
              inner: { -half($0) }, outer: { -half($0) + edgeWidth($0) },
              fill: color(driveEdge, 0.88))
        strip(from: 0, to: 1,
              inner: { half($0) }, outer: { half($0) - edgeWidth($0) },
              fill: color(driveEdge, 0.88))

        // Dashed amber centre line, travelling toward the viewer as the clip runs.
        let period = 0.12
        let dashLength = 0.062
        let phase = t * 0.22
        let dashHalf: (CGFloat) -> CGFloat = { max(0.55, half($0) * 0.010) }
        let dashCount = Int(ceil(1 / period)) + 2
        for index in -1...dashCount {
            var start = CGFloat(index) * period + phase
            var end = start + dashLength
            if end <= 0 || start >= 1 { continue }
            start = max(start, 0)
            end = min(end, 1)
            // The road parameter is not linear on screen: this puts the dashes in perspective.
            let lower = pow(start, 2.1)
            let upper = pow(end, 2.1)
            guard upper - lower > 0.004 else { continue }
            strip(from: lower, to: upper,
                  inner: { -dashHalf($0) }, outer: { dashHalf($0) },
                  fill: color(driveDash))
        }

        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// A short dusk-drive clip, so the demo's video recent has a real frame.
    /// `.mov` output keeps a QuickTime container; anything else is an MP4.
    @discardableResult
    static func video(to url: URL, seconds: Double = 6, fps: Int32 = 30, width: Int = 1280, height: Int = 720) -> Bool {
        try? FileManager.default.removeItem(at: url)
        let fileType: AVFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: fileType) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attributes
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(1, Int(seconds * Double(fps)))
        var appended = true
        for index in 0..<frameCount {
            var waited = 0
            while !input.isReadyForMoreMediaData && waited < 2_000 {
                Thread.sleep(forTimeInterval: 0.001)
                waited += 1
            }
            guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else {
                appended = false
                break
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else {
                appended = false
                break
            }
            let progress = frameCount > 1 ? Double(index) / Double(frameCount - 1) : 0
            guard let frame = coastDrive(width: width, height: height, progress: progress) else {
                appended = false
                break
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )
            ctx?.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            if !adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) {
                appended = false
                break
            }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        return appended && writer.status == .completed
    }
}
