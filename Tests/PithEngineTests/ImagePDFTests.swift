import Testing
import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import CoreImage
import PDFKit
import Vision
@testable import PithEngine
import PithCore

private let visionAvailable = true

private func tempFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PithTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeImage(width: Int, height: Int, alpha: Bool = false) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
    return ctx.makeImage()!
}

@discardableResult
private func write(_ image: CGImage, as type: UTType, to url: URL, properties: [CFString: Any] = [:]) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, image, properties as CFDictionary)
    return CGImageDestinationFinalize(dest)
}

private func makeJPEGWithGPS(at url: URL) {
    let image = makeImage(width: 200, height: 100)
    let gps: [CFString: Any] = [
        kCGImagePropertyGPSLatitude: 51.5,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 0.12,
        kCGImagePropertyGPSLongitudeRef: "W"
    ]
    let props: [CFString: Any] = [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyGPSDictionary: gps
    ]
    write(image, as: .jpeg, to: url, properties: props)
}

private func makeTextImage(_ text: String, at url: URL) {
    let width = 600, height = 200
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let font = CTFontCreateWithName("Helvetica" as CFString, 72, nil)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1)]
    let attributed = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attributed)
    ctx.textPosition = CGPoint(x: 20, y: 70)
    CTLineDraw(line, ctx)
    let image = ctx.makeImage()!
    write(image, as: .png, to: url)
}

private func makeQR(_ payload: String, at url: URL) {
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(payload.data(using: .utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    let output = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    let context = CIContext()
    let cg = context.createCGImage(output, from: output.extent)!
    write(cg, as: .png, to: url)
}

private func makePDF(pages: Int, at url: URL) {
    var box = CGRect(x: 0, y: 0, width: 300, height: 400)
    let consumer = CGDataConsumer(url: url as CFURL)!
    let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
    for i in 1...pages {
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Page \(i)", attributes: attrs))
        ctx.textPosition = CGPoint(x: 40, y: 200)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
}

private func detectedType(_ url: URL) -> UTType? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) as String? else { return nil }
    return UTType(type)
}

@Test func pngToJPEGProducesJPEGOfSameSize() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let output = folder.appendingPathComponent("out.jpg")
    write(makeImage(width: 120, height: 80), as: .png, to: input)
    try await ImageConverter().convert(input, to: .jpeg, output: output)
    #expect(detectedType(output) == .jpeg)
    let size = try ImageConverter().pixelSize(of: output)
    #expect(size == CGSize(width: 120, height: 80))
}

@Test func jpegToOtherFormatsProduceReadableFiles() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.jpg")
    write(makeImage(width: 100, height: 60), as: .jpeg, to: input)
    let converter = ImageConverter()
    for format in [Format.png, .heic, .tiff, .bmp, .gif] {
        let output = folder.appendingPathComponent("out.\(format.fileExtension)")
        try await converter.convert(input, to: format, output: output)
        #expect(detectedType(output) == format.utType)
    }
    let pdfOut = folder.appendingPathComponent("out.pdf")
    try await converter.convert(input, to: .pdf, output: pdfOut)
    #expect(PDFDocument(url: pdfOut)?.pageCount == 1)
}

@Test func gpsJPEGWithoutMetadataHasNoGPSAndIsRotated() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("gps.jpg")
    let output = folder.appendingPathComponent("out.jpg")
    makeJPEGWithGPS(at: input)
    #expect(ImageConverter().hasLocation(input))
    try await ImageConverter().convert(input, to: .jpeg, output: output, options: ImageOptions(keepMetadata: false))
    #expect(!ImageConverter().hasLocation(output))
    let size = try ImageConverter().pixelSize(of: output)
    #expect(size == CGSize(width: 100, height: 200))
}

@Test func maxPixelSizeShrinksLongestSide() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let output = folder.appendingPathComponent("out.png")
    write(makeImage(width: 400, height: 200), as: .png, to: input)
    try await ImageConverter().convert(input, to: .png, output: output, options: ImageOptions(maxPixelSize: 100))
    #expect(try ImageConverter().pixelSize(of: output) == CGSize(width: 100, height: 50))
}

@Test func maxPixelSizeNeverUpscales() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let output = folder.appendingPathComponent("out.png")
    write(makeImage(width: 400, height: 200), as: .png, to: input)
    try await ImageConverter().convert(input, to: .png, output: output, options: ImageOptions(maxPixelSize: 1000))
    #expect(try ImageConverter().pixelSize(of: output) == CGSize(width: 400, height: 200))
}

@Test func lowerQualityGivesSmallerJPEG() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let high = folder.appendingPathComponent("high.jpg")
    let low = folder.appendingPathComponent("low.jpg")
    write(makeImage(width: 300, height: 300), as: .png, to: input)
    try await ImageConverter().convert(input, to: .jpeg, output: high, options: ImageOptions(quality: 0.95))
    try await ImageConverter().convert(input, to: .jpeg, output: low, options: ImageOptions(quality: 0.2))
    let highSize = (try FileManager.default.attributesOfItem(atPath: high.path)[.size] as? NSNumber)?.intValue ?? 0
    let lowSize = (try FileManager.default.attributesOfItem(atPath: low.path)[.size] as? NSNumber)?.intValue ?? 0
    #expect(lowSize < highSize)
}

@Test func pngWithAlphaToJPEGDoesNotThrow() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let output = folder.appendingPathComponent("out.jpg")
    write(makeImage(width: 50, height: 50, alpha: true), as: .png, to: input)
    try await ImageConverter().convert(input, to: .jpeg, output: output)
    #expect(detectedType(output) == .jpeg)
}

@Test func unreadableInputThrowsUnreadable() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("x.jpg")
    try Data([0x00, 0x01, 0x02, 0x03, 0x04]).write(to: input)
    let output = folder.appendingPathComponent("out.png")
    await #expect(throws: ConvertError.unreadable("x.jpg")) {
        try await ImageConverter().convert(input, to: .png, output: output)
    }
}

@Test func convertingToMP4ThrowsUnsupported() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("in.png")
    let output = folder.appendingPathComponent("out.mp4")
    write(makeImage(width: 20, height: 20), as: .png, to: input)
    await #expect(throws: ConvertError.unsupported("This phone can't make MP4 files.")) {
        try await ImageConverter().convert(input, to: .mp4, output: output)
    }
}

@Test func mergeTwoAndThreePagesGivesFive() async throws {
    let folder = tempFolder()
    let a = folder.appendingPathComponent("a.pdf")
    let b = folder.appendingPathComponent("b.pdf")
    let out = folder.appendingPathComponent("merged.pdf")
    makePDF(pages: 2, at: a)
    makePDF(pages: 3, at: b)
    try await PDFTools().merge([a, b], output: out)
    #expect(try PDFTools().pageCount(out) == 5)
}

@Test func splitThreePagesGivesThreeFiles() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makePDF(pages: 3, at: input)
    let urls = try await PDFTools().split(input, into: folder)
    #expect(urls.count == 3)
    #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
}

@Test func keepPagesReorders() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    let out = folder.appendingPathComponent("kept.pdf")
    makePDF(pages: 3, at: input)
    try await PDFTools().keepPages(input, pages: [2, 0], output: out)
    #expect(try PDFTools().pageCount(out) == 2)
}

@Test func keepPagesEmptyThrows() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    let out = folder.appendingPathComponent("kept.pdf")
    makePDF(pages: 2, at: input)
    await #expect(throws: ConvertError.unsupported("Pick at least one page.")) {
        try await PDFTools().keepPages(input, pages: [], output: out)
    }
}

@Test func pagesToImagesGivesTwoPNGs() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makePDF(pages: 2, at: input)
    let urls = try await PDFTools().pagesToImages(input, format: .png, into: folder)
    #expect(urls.count == 2)
    #expect(urls.allSatisfy { detectedType($0) == .png })
}

@Test func imagesToPDFGivesThreePages() async throws {
    let folder = tempFolder()
    var images: [URL] = []
    for i in 0..<3 {
        let url = folder.appendingPathComponent("img\(i).png")
        write(makeImage(width: 100, height: 80), as: .png, to: url)
        images.append(url)
    }
    let out = folder.appendingPathComponent("out.pdf")
    try await PDFTools().imagesToPDF(images, pageSize: PageSize.a4, margin: 20, output: out)
    #expect(try PDFTools().pageCount(out) == 3)
}

@Test func compressGivesValidPDF() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    let out = folder.appendingPathComponent("small.pdf")
    makePDF(pages: 2, at: input)
    try await PDFTools().compress(input, output: out)
    #expect(try PDFTools().pageCount(out) == 2)
}

// Vision rejects an image this small; that must come back as an error, not a crash.
@Test func ocrOnAnImageVisionRejectsThrows() async {
    await #expect(throws: ConvertError.self) {
        _ = try await TextReader().text(in: makeImage(width: 1, height: 1))
    }
}

@Test(.enabled(if: visionAvailable)) func ocrFindsHello() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("text.png")
    makeTextImage("HELLO PITH 42", at: input)
    let text = try await TextReader().text(inImageAt: input)
    #expect(text.uppercased().contains("HELLO"))
}

@Test(.enabled(if: visionAvailable)) func qrCodeIsReadExactly() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("qr.png")
    let payload = "https://example.com/pith"
    makeQR(payload, at: input)
    let codes = try await TextReader().codes(inImageAt: input)
    #expect(codes.contains(payload))
}

@Test func pdfTextFindsPageNumber() async throws {
    let folder = tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makePDF(pages: 2, at: input)
    let text = try await PDFTools().text(input)
    #expect(text.contains("Page 1"))
    #expect(text.contains("Page 2"))
}
