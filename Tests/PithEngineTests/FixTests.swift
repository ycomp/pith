import Testing
import Foundation
import CoreGraphics
import CoreImage
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
@testable import PithEngine
import PithCore

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PithFixTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func canvas(width: Int, height: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx
}

private func write(_ image: CGImage, as type: UTType, to url: URL, orientation: Int = 1) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    let properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
    CGImageDestinationAddImage(dest, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
}

private func qrImage(_ payload: String) -> CGImage {
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(Data(payload.utf8), forKey: "inputMessage")
    let output = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    return CIContext().createCGImage(output, from: output.extent)!
}

private func makeNoiseJPEG(at url: URL) {
    let width = 1200, height = 900
    let ctx = canvas(width: width, height: height)
    let bytes = ctx.data!.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * height)
    var seed: UInt64 = 42
    for index in 0..<(ctx.bytesPerRow * height) {
        seed = seed &* 6364136223846793005 &+ 1
        bytes[index] = UInt8(truncatingIfNeeded: seed >> 33)
    }
    write(ctx.makeImage()!, as: .jpeg, to: url)
}

private func makeDocument(pages: Int, at url: URL) {
    var box = CGRect(x: 0, y: 0, width: 300, height: 400)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    for _ in 0..<pages {
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 40, width: 100, height: 100))
        ctx.endPDFPage()
    }
    ctx.closePDF()
}

/// Silent MPEG-1 layer III frames (128 kbps, 44.1 kHz). Apple's frameworks can't write MP3.
private func makeMP3(frames: Int, at url: URL) throws {
    var frame = Data([0xFF, 0xFB, 0x90, 0x00])
    frame.append(Data(count: 413))
    var data = Data()
    for _ in 0..<frames { data.append(frame) }
    try data.write(to: url)
}

private func size(of url: URL) throws -> Int {
    try Data(contentsOf: url).count
}

@Test func compressingAPDFKeepsEveryPage() async throws {
    let folder = try tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makeDocument(pages: 3, at: input)
    let result = try await Convert.run(.tool(.compress, ToolSettings()), inputs: [input], into: folder)
    #expect(result.outputs.map(\.lastPathComponent) == ["doc compressed.pdf"])
    let output = try #require(result.outputs.first)
    let document = try #require(PDFDocument(url: output))
    #expect(document.pageCount == 3)
    #expect(document.page(at: 2)?.bounds(for: .mediaBox).size == CGSize(width: 300, height: 400))
}

@Test func splittingNeverOverwrites() async throws {
    let folder = try tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makeDocument(pages: 2, at: input)
    let existing = folder.appendingPathComponent("doc page 1.pdf")
    try Data("keep me".utf8).write(to: existing)

    let outputs = try await PDFTools().split(input, into: folder)

    #expect(try Data(contentsOf: existing) == Data("keep me".utf8))
    #expect(outputs.count == 2)
    #expect(!outputs.map(\.lastPathComponent).contains("doc page 1.pdf"))
    #expect(outputs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
}

@Test func pagesToImagesNeverOverwrites() async throws {
    let folder = try tempFolder()
    let input = folder.appendingPathComponent("doc.pdf")
    makeDocument(pages: 2, at: input)
    let existing = folder.appendingPathComponent("doc page 1.png")
    try Data("keep me".utf8).write(to: existing)

    let outputs = try await PDFTools().pagesToImages(input, format: .png, into: folder)

    #expect(try Data(contentsOf: existing) == Data("keep me".utf8))
    #expect(outputs.count == 2)
    #expect(!outputs.map(\.lastPathComponent).contains("doc page 1.png"))
}

@Test func trimmingAnMP3MakesAnM4A() async throws {
    let folder = try tempFolder()
    let input = folder.appendingPathComponent("song.mp3")
    try makeMP3(frames: 120, at: input)
    var settings = ToolSettings()
    settings.start = 0.5
    settings.end = 1.5

    let result = try await Convert.run(.tool(.trim, settings), inputs: [input], into: folder)

    #expect(result.outputs.map(\.lastPathComponent) == ["song trimmed.m4a"])
    let output = try #require(result.outputs.first)
    let duration = try await AudioConverter().duration(output)
    #expect(abs(duration - 1) < 0.2)
}

@Test func picturesToPDFFollowsTheRotationTag() async throws {
    let folder = try tempFolder()
    let input = folder.appendingPathComponent("turned.jpg")
    write(canvas(width: 200, height: 100).makeImage()!, as: .jpeg, to: input, orientation: 6)
    let output = folder.appendingPathComponent("out.pdf")

    try await PDFTools().imagesToPDF([input], output: output)

    let page = try #require(PDFDocument(url: output)?.page(at: 0))
    #expect(page.bounds(for: .mediaBox).size == CGSize(width: 100, height: 200))
}

@Test func codesAreReadTheWayThePictureIsSeen() async throws {
    let folder = try tempFolder()
    // Stored sideways: the code on the left is the top one once the rotation tag is applied.
    let ctx = canvas(width: 900, height: 600)
    let top = qrImage("top"), bottom = qrImage("bottom")
    ctx.draw(top, in: CGRect(x: 60, y: 60, width: top.width, height: top.height))
    ctx.draw(bottom, in: CGRect(x: 560, y: 320, width: bottom.width, height: bottom.height))
    let input = folder.appendingPathComponent("codes.png")
    write(ctx.makeImage()!, as: .png, to: input, orientation: 6)

    let codes = try await TextReader().codes(inImageAt: input)

    #expect(codes == ["top", "bottom"])
}

@Test func textIsReadTheWayThePictureIsSeen() async throws {
    let folder = try tempFolder()
    let upright = canvas(width: 800, height: 400)
    let font = CTFontCreateWithName("Helvetica" as CFString, 72, nil)
    for (word, y) in [("MORNING", 270.0), ("EVENING", 70.0)] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: word, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        upright.textPosition = CGPoint(x: 80, y: y)
        CTLineDraw(line, upright)
    }
    // Stored upside down, tagged to be turned back.
    let stored = canvas(width: 800, height: 400)
    stored.translateBy(x: 800, y: 400)
    stored.rotate(by: .pi)
    stored.draw(upright.makeImage()!, in: CGRect(x: 0, y: 0, width: 800, height: 400))
    let input = folder.appendingPathComponent("words.png")
    write(stored.makeImage()!, as: .png, to: input, orientation: 3)

    let text = try await TextReader().text(inImageAt: input)

    #expect(text.uppercased() == "MORNING\nEVENING")
}

@Test(arguments: [(UTType.jpeg, "jpg"), (UTType.heic, "heic")])
func compressAimsAtTheByteSize(type: UTType, ext: String) async throws {
    let folder = try tempFolder()
    let jpeg = folder.appendingPathComponent("noise.jpg")
    makeNoiseJPEG(at: jpeg)
    let input = folder.appendingPathComponent("input.\(ext)")
    try await ImageConverter().convert(jpeg, to: type == .jpeg ? .jpeg : .heic, output: input, options: ImageOptions(quality: 1))

    for target in [500_000, 100_000, 15_000] {
        let output = folder.appendingPathComponent("\(target).\(ext)")
        try await ImageConverter().rewrite(input, output: output, options: ImageOptions(quality: 0.95, targetBytes: target))
        let bytes = try size(of: output)
        #expect(bytes <= target)
        #expect(bytes > target / 4)
    }
}
