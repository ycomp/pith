import Testing
import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
@testable import PithEngine
import PithCore

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PithFileFix-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func canvas(_ width: Int, _ height: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx
}

private func makePicture(_ type: UTType, at url: URL) throws {
    let ctx = canvas(120, 80)
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
    try #require(CGImageDestinationFinalize(dest))
}

private func pictureType(_ url: URL) -> UTType? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) as String? else { return nil }
    return UTType(type)
}

/// Half a second of tone. The file type follows the extension.
private func makeSound(at url: URL, format: AudioFormatID) throws {
    let settings: [String: Any] = [AVFormatIDKey: format, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 22_050))
    buffer.frameLength = 22_050
    let samples = try #require(buffer.floatChannelData)[0]
    for i in 0..<22_050 { samples[i] = Float(sin(Double(i) * 0.06)) * 0.3 }
    try file.write(from: buffer)
}

// MARK: - File extensions

@Test(arguments: [("jpeg", UTType.jpeg), ("jpe", .jpeg), ("tif", .tiff), ("heif", .heic)])
func otherSpellingsOfAPictureConvert(ext: String, type: UTType) async throws {
    let dir = try folder()
    let input = dir.appendingPathComponent("in.\(ext)")
    try makePicture(type, at: input)
    let result = try await Convert.run(.convert(to: .png), inputs: [input], into: dir)
    #expect(result.outputs.map(\.lastPathComponent) == ["in.png"])
    #expect(pictureType(try #require(result.outputs.first)) == .png)
}

@Test func anAACFileConverts() async throws {
    let dir = try folder()
    let input = dir.appendingPathComponent("tone.aac")
    try makeSound(at: input, format: kAudioFormatMPEG4AAC)
    let result = try await Convert.run(.convert(to: .wav), inputs: [input], into: dir)
    #expect(result.outputs.map(\.lastPathComponent) == ["tone.wav"])
}

@Test(arguments: [
    (Tool.resize, "tif", UTType.tiff, "in small.tiff"),
    (Tool.stripMetadata, "heif", UTType.heic, "in clean.heic"),
    (Tool.stripMetadata, "jpeg", UTType.jpeg, "in clean.jpg"),
    (Tool.resize, "jpg", UTType.png, "in small.png")
])
func resizeAndRemoveInfoKeepDataAndNameTogether(tool: Tool, ext: String, type: UTType, name: String) async throws {
    let dir = try folder()
    let input = dir.appendingPathComponent("in.\(ext)")
    try makePicture(type, at: input)
    let result = try await Convert.run(.tool(tool, ToolSettings()), inputs: [input], into: dir)
    #expect(result.outputs.map(\.lastPathComponent) == [name])
    #expect(pictureType(try #require(result.outputs.first)) == type)
}

// MARK: - Everything offered

@Test func everyOfferedPictureFormatConverts() async throws {
    let dir = try folder()
    let inputs: [(String, UTType)] = [("jpg", .jpeg), ("jpeg", .jpeg), ("png", .png), ("heic", .heic), ("heif", .heic),
                                      ("tif", .tiff), ("tiff", .tiff), ("bmp", .bmp), ("gif", .gif)]
    for (ext, type) in inputs {
        let input = dir.appendingPathComponent("in-\(ext).\(ext)")
        try makePicture(type, at: input)
        try await expectEveryOfferWorks(input, in: dir)
    }
}

@Test func everyOfferedVideoFormatConverts() async throws {
    let dir = try folder()
    let mov = try await makeVideo(seconds: 1, in: dir)
    var inputs = [mov]
    for format in [Format.mp4, .m4v] {
        let url = dir.appendingPathComponent("source.\(format.fileExtension)")
        try await VideoConverter().convert(mov, to: format, output: url)
        inputs.append(url)
    }
    let qt = dir.appendingPathComponent("source.qt")
    try FileManager.default.copyItem(at: mov, to: qt)
    inputs.append(qt)
    for input in inputs { try await expectEveryOfferWorks(input, in: dir) }
}

@Test func everyOfferedSoundFormatConverts() async throws {
    let dir = try folder()
    let wav = dir.appendingPathComponent("source.wav")
    try makeSound(at: wav, format: kAudioFormatLinearPCM)
    var inputs = [wav]
    for (ext, format) in [("m4a", Format.m4a), ("aiff", .aiff), ("caf", .caf), ("flac", .flac)] {
        let url = dir.appendingPathComponent("source.\(ext)")
        try await AudioConverter().convert(wav, to: format, output: url)
        inputs.append(url)
    }
    let aac = dir.appendingPathComponent("tone.aac")
    try makeSound(at: aac, format: kAudioFormatMPEG4AAC)
    let aif = dir.appendingPathComponent("source.aif")
    try FileManager.default.copyItem(at: dir.appendingPathComponent("source.aiff"), to: aif)
    let alac = dir.appendingPathComponent("lossless.alac")
    try await AudioConverter().convert(wav, to: .alac, output: alac)
    let mp3 = dir.appendingPathComponent("silence.mp3")
    var frame = Data([0xFF, 0xFB, 0x90, 0x00])
    frame.append(Data(count: 413))
    try Data((0..<60).flatMap { _ in frame }).write(to: mp3)
    inputs += [aac, aif, alac, mp3]
    for input in inputs { try await expectEveryOfferWorks(input, in: dir) }
}

private func expectEveryOfferWorks(_ input: URL, in dir: URL) async throws {
    let source = try #require(Format.detect(fileExtension: input.pathExtension))
    let offers = Catalog.outputs(for: source, caps: Engine.capabilities)
    #expect(!offers.isEmpty)
    for format in offers {
        let label: Comment = "\(input.lastPathComponent) to \(format.displayName)"
        do {
            let out = try folder()
            let result = try await Convert.run(.convert(to: format), inputs: [input], into: out)
            let output = try #require(result.outputs.first, label)
            #expect(output.pathExtension == format.fileExtension, label)
            let bytes = try Data(contentsOf: output).count
            #expect(bytes > 0, label)
            if format.kind == .image { #expect(pictureType(output) == format.utType, label) }
        } catch {
            Issue.record("\(label.rawValue): \(error.localizedDescription)")
        }
    }
}

// MARK: - PDF pages

/// A 300 by 400 page with a blue square in its bottom left corner and a line of text in the middle.
private func makePDF(at url: URL, origin: CGPoint = .zero, rotation: Int = 0, pages: Int = 1) throws {
    var box = CGRect(origin: origin, size: CGSize(width: 300, height: 400))
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for _ in 0..<pages {
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: origin.x, y: origin.y, width: 100, height: 100))
        let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "Hello", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        ctx.textPosition = CGPoint(x: origin.x + 100, y: origin.y + 200)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if rotation != 0 {
        let document = try #require(PDFDocument(url: url))
        for i in 0..<document.pageCount { document.page(at: i)?.rotation = rotation }
        try save(document, over: url)
    }
}

/// PDFKit reads lazily, so a document can't be written straight over its own file.
private func save(_ document: PDFDocument, over url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
    let copy = url.deletingLastPathComponent().appendingPathComponent("copy-\(UUID().uuidString).pdf")
    try #require(document.write(to: copy, withOptions: options))
    try FileManager.default.removeItem(at: url)
    try FileManager.default.moveItem(at: copy, to: url)
}

/// The first page of a PDF the engine made (its box starts at 0,0), as a picture.
private func picture(ofPDF url: URL) throws -> CGImage {
    let page = try #require(CGPDFDocument(url as CFURL)?.page(at: 1))
    let box = page.getBoxRect(.mediaBox)
    let ctx = canvas(Int(box.width), Int(box.height))
    ctx.drawPDFPage(page)
    return try #require(ctx.makeImage())
}

private func picture(at url: URL) throws -> CGImage {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
}

/// Red, green and blue at a point counted from the bottom left, in fractions of the picture.
private func color(_ image: CGImage, _ x: Double, _ y: Double) throws -> [UInt8] {
    let ctx = canvas(image.width, image.height)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    let column = Int(x * Double(image.width))
    let row = image.height - 1 - Int(y * Double(image.height))
    let at = row * ctx.bytesPerRow + column * 4
    return [bytes[at], bytes[at + 1], bytes[at + 2]]
}

private func isBlue(_ c: [UInt8]) -> Bool { c[2] > 200 && c[0] < 80 }
private func isWhite(_ c: [UInt8]) -> Bool { c.allSatisfy { $0 > 240 } }

/// The page as compress and pages to images each make it, both measured in page points.
private func outputs(of input: URL) async throws -> [(name: String, image: CGImage, size: CGSize)] {
    let dir = try folder()
    let compressed = dir.appendingPathComponent("out.pdf")
    try await PDFTools().compress(input, output: compressed)
    let pdf = try picture(ofPDF: compressed)
    let png = try picture(at: try #require(try await PDFTools().pagesToImages(input, format: .png, into: dir).first))
    return [("compress", pdf, CGSize(width: pdf.width, height: pdf.height)),
            ("images", png, CGSize(width: png.width / 2, height: png.height / 2))]
}

@Test(arguments: [CGPoint(x: 1000, y: 1000), CGPoint(x: -150, y: -200)])
func pagesWhoseBoxStartsElsewhereKeepTheirContent(origin: CGPoint) async throws {
    let input = try folder().appendingPathComponent("moved.pdf")
    try makePDF(at: input, origin: origin)
    for output in try await outputs(of: input) {
        let corner = try color(output.image, 50.0 / 300, 50.0 / 400)
        #expect(isBlue(corner), "\(output.name)")
    }
}

@Test(arguments: [0, 90, 180, 270], [CGPoint.zero, CGPoint(x: 1000, y: -200)])
func turnedPagesComeOutAsAViewerShowsThem(rotation: Int, origin: CGPoint) async throws {
    let input = try folder().appendingPathComponent("turned.pdf")
    try makePDF(at: input, origin: origin, rotation: rotation)
    let turned = rotation == 90 || rotation == 270
    let size = turned ? CGSize(width: 400, height: 300) : CGSize(width: 300, height: 400)
    // Turning clockwise moves the bottom left corner to the top left, top right, then bottom right.
    let corners: [Int: (Bool, Bool)] = [0: (false, false), 90: (false, true), 180: (true, true), 270: (true, false)]
    let marked = try #require(corners[rotation])
    for output in try await outputs(of: input) {
        #expect(output.size == size, "\(output.name)")
        for right in [false, true] {
            for top in [false, true] {
                let c = try color(output.image, right ? 1 - 30 / size.width : 30 / size.width,
                                  top ? 1 - 30 / size.height : 30 / size.height)
                let expected = (right, top) == marked ? isBlue(c) : isWhite(c)
                #expect(expected, "\(output.name) right \(right) top \(top) is \(c)")
            }
        }
    }
}

@Test func notesAndFilledFieldsStayVisible() async throws {
    let input = try folder().appendingPathComponent("form.pdf")
    try makePDF(at: input)
    let document = try #require(PDFDocument(url: input))
    let page = try #require(document.page(at: 0))
    let note = PDFAnnotation(bounds: CGRect(x: 200, y: 60, width: 24, height: 24), forType: .text, withProperties: nil)
    note.contents = "A note"
    page.addAnnotation(note)
    let field = PDFAnnotation(bounds: CGRect(x: 40, y: 300, width: 220, height: 50), forType: .widget, withProperties: nil)
    field.widgetFieldType = .text
    field.fieldName = "name"
    field.font = .systemFont(ofSize: 36)
    field.widgetStringValue = "MMMMMM"
    page.addAnnotation(field)
    try save(document, over: input)

    for output in try await outputs(of: input) {
        for (label, rect) in [("note", note.bounds), ("field", field.bounds)] {
            var marks = 0
            for x in stride(from: rect.minX + 1, to: rect.maxX - 1, by: 1) {
                for y in stride(from: rect.minY + 1, to: rect.maxY - 1, by: 1) {
                    if try !isWhite(color(output.image, x / 300, y / 400)) { marks += 1 }
                }
            }
            #expect(marks > 20, "\(label) in \(output.name)")
        }
    }
}

// MARK: - Passwords

private func protect(_ url: URL, userPassword: String?) throws {
    let document = try #require(PDFDocument(url: url))
    var options: [PDFDocumentWriteOption: Any] = [.ownerPasswordOption: "owner"]
    if let userPassword { options[.userPasswordOption] = userPassword }
    try save(document, over: url, options: options)
}

@Test func everyPDFFunctionRefusesALockedPDF() async throws {
    let dir = try folder()
    let input = dir.appendingPathComponent("locked.pdf")
    try makePDF(at: input, pages: 2)
    let plain = dir.appendingPathComponent("plain.pdf")
    try makePDF(at: plain)
    try protect(input, userPassword: "secret")
    let out = try folder()
    let output = out.appendingPathComponent("out.pdf")
    let locked = ConvertError.unsupported("This PDF is locked.")
    let tools = PDFTools()

    #expect(throws: locked) { try tools.pageCount(input) }
    await #expect(throws: locked) { try await tools.compress(input, output: output) }
    await #expect(throws: locked) { _ = try await tools.pagesToImages(input, format: .png, into: out) }
    await #expect(throws: locked) { _ = try await tools.text(input) }
    await #expect(throws: locked) { _ = try await tools.split(input, into: out) }
    await #expect(throws: locked) { try await tools.keepPages(input, pages: [0], output: output) }
    await #expect(throws: locked) { try await tools.merge([plain, input], output: output) }
    var settings = ToolSettings()
    settings.pages = [1]
    let remove = Job.tool(.removePages, settings)
    await #expect(throws: locked) { _ = try await Convert.run(remove, inputs: [input], into: out) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [])
}

@Test func aPDFWithOnlyAnOwnerPasswordStillWorks() async throws {
    let dir = try folder()
    let input = dir.appendingPathComponent("owned.pdf")
    try makePDF(at: input, pages: 2)
    try protect(input, userPassword: nil)
    #expect(try #require(PDFDocument(url: input)).isEncrypted)
    let out = try folder()
    let tools = PDFTools()

    func expectContent(_ url: URL, _ label: Comment) throws {
        let corner = try color(picture(ofPDF: url), 50.0 / 300, 50.0 / 400)
        #expect(isBlue(corner), label)
    }
    #expect(try tools.pageCount(input) == 2)
    for output in try await outputs(of: input) {
        #expect(isBlue(try color(output.image, 50.0 / 300, 50.0 / 400)), "\(output.name)")
    }
    let text = try await tools.text(input)
    #expect(text.contains("Hello"))
    let parts = try await tools.split(input, into: out)
    #expect(parts.count == 2)
    try expectContent(try #require(parts.first), "split")
    let kept = out.appendingPathComponent("kept.pdf")
    try await tools.keepPages(input, pages: [1], output: kept)
    try expectContent(kept, "keep")
    let merged = out.appendingPathComponent("merged.pdf")
    try await tools.merge([input, input], output: merged)
    #expect(try tools.pageCount(merged) == 4)
    try expectContent(merged, "merge")
}

// MARK: - Cropped PDF pages

/// A 300 by 400 page cropped to 120 by 90 points. Inside the crop the bottom left quarter is red,
/// the rest is white. Everything outside the crop is blue.
private func makeCroppedPDF(at url: URL, origin: CGPoint, rotation: Int, fromCorner: Bool = false) throws {
    var box = CGRect(origin: origin, size: CGSize(width: 300, height: 400))
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    let crop = CGRect(x: origin.x + (fromCorner ? 0 : 60), y: origin.y + (fromCorner ? 0 : 200), width: 120, height: 90)
    ctx.beginPDFPage(nil)
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
    ctx.fill(box)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(crop)
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: crop.minX, y: crop.minY, width: 60, height: 45))
    ctx.endPDFPage()
    ctx.closePDF()
    let document = try #require(PDFDocument(url: url))
    let page = try #require(document.page(at: 0))
    // Cropping from the corner also reaches past the page, which a viewer ignores.
    page.setBounds(fromCorner ? CGRect(x: crop.minX - 50, y: crop.minY - 50, width: 170, height: 140) : crop, for: .cropBox)
    page.rotation = rotation
    try save(document, over: url)
}

private func isRed(_ c: [UInt8]) -> Bool { c[0] > 200 && c[1] < 80 && c[2] < 80 }

@Test(arguments: [0, 90, 180, 270], [CGPoint.zero, CGPoint(x: 1000, y: -200)])
func croppedPagesStayCropped(rotation: Int, origin: CGPoint) async throws {
    for fromCorner in [false, true] {
        let input = try folder().appendingPathComponent("cropped.pdf")
        try makeCroppedPDF(at: input, origin: origin, rotation: rotation, fromCorner: fromCorner)
        let size = rotation % 180 == 0 ? CGSize(width: 120, height: 90) : CGSize(width: 90, height: 120)
        let corners: [Int: (Bool, Bool)] = [0: (false, false), 90: (false, true), 180: (true, true), 270: (true, false)]
        let marked = try #require(corners[rotation])
        for output in try await outputs(of: input) {
            #expect(output.size == size, "\(output.name) from corner \(fromCorner)")
            for x in [0.05, 0.25, 0.75, 0.95] {
                for y in [0.05, 0.25, 0.75, 0.95] {
                    let c = try color(output.image, x, y)
                    let expected = (x > 0.5, y > 0.5) == marked ? isRed(c) : isWhite(c)
                    #expect(expected, "\(output.name) from corner \(fromCorner) at \(x), \(y) is \(c)")
                }
            }
        }
    }
}

/// A 300 by 400 page with the given crop box, written by hand because PDFKit won't write a broken one.
/// The bottom left quarter is red, the rest is white.
private func makeHandWrittenPDF(at url: URL, cropBox: String) throws {
    let content = "1 1 1 rg 0 0 300 400 re f 1 0 0 rg 0 0 150 200 re f"
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /CropBox \(cropBox) /Contents 4 0 R >>",
        "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
    ]
    var text = "%PDF-1.4\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(text.utf8.count)
        text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let start = text.utf8.count
    text += "xref\n0 5\n0000000000 65535 f \n"
    for offset in offsets { text += String(format: "%010d 00000 n \n", offset) }
    text += "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
    try Data(text.utf8).write(to: url)
}

@Test(arguments: ["[0 0 0 0]", "[1000 1000 1100 1100]"])
func aBrokenCropShowsTheWholePage(cropBox: String) async throws {
    let input = try folder().appendingPathComponent("broken.pdf")
    try makeHandWrittenPDF(at: input, cropBox: cropBox)
    let page = try #require(PDFDocument(url: input)?.page(at: 0))
    #expect(page.bounds(for: .cropBox).isEmpty)
    for output in try await outputs(of: input) {
        #expect(output.size == CGSize(width: 300, height: 400), "\(output.name)")
        #expect(isRed(try color(output.image, 0.25, 0.25)), "\(output.name)")
        #expect(isWhite(try color(output.image, 0.75, 0.75)), "\(output.name)")
    }
}

// MARK: - Cancel

/// Holds a job at its first progress report until the test has canceled it.
private func cancelAtFirstProgress(_ job: @escaping @Sendable (@escaping ProgressHandler) async throws -> Void) async -> (error: (any Error)?, reports: Int) {
    let (started, signal) = AsyncStream.makeStream(of: Void.self)
    let gate = DispatchSemaphore(value: 0)
    let counter = Counter()
    let task = Task {
        defer { signal.finish() }
        try await job { _ in
            if counter.next() == 1 {
                signal.yield()
                gate.wait()
            }
        }
    }
    for await _ in started { break }
    task.cancel()
    gate.signal()
    do {
        try await task.value
        return (nil, counter.count)
    } catch {
        return (error, counter.count)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func next() -> Int { lock.withLock { value += 1; return value } }
}

@Test func aCanceledPDFCompressStopsAndLeavesNothing() async throws {
    let input = try folder().appendingPathComponent("long.pdf")
    try makePDF(at: input, pages: 6)
    let out = try folder()
    let result = await cancelAtFirstProgress { progress in
        try await PDFTools().compress(input, output: out.appendingPathComponent("out.pdf"), progress: progress)
    }
    #expect(result.error as? ConvertError == .cancelled)
    #expect(result.reports == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [])
}

@Test func aCanceledSplitLeavesNoPages() async throws {
    let input = try folder().appendingPathComponent("long.pdf")
    try makePDF(at: input, pages: 4)
    let out = try folder()
    let result = await cancelAtFirstProgress { progress in
        _ = try await PDFTools().split(input, into: out, progress: progress)
    }
    #expect(result.error as? ConvertError == .cancelled)
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [])
}

@Test func aCanceledPictureJobDoesNotReplaceANewerResult() async throws {
    let input = try folder().appendingPathComponent("in.png")
    try makePicture(.png, at: input)
    let out = try folder()
    let output = out.appendingPathComponent("in.jpg")
    try Data("newer".utf8).write(to: output)
    let result = await cancelAtFirstProgress { progress in
        try await ImageConverter().convert(input, to: .jpeg, output: output, progress: progress)
    }
    #expect(result.error as? ConvertError == .cancelled)
    #expect(try Data(contentsOf: output) == Data("newer".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["in.jpg"])
}

@Test func aCanceledZipLeavesNothing() async throws {
    // Random bytes don't compress, so the zip is still being made when the cancel comes.
    let input = try folder().appendingPathComponent("big.bin")
    var generator = SystemRandomNumberGenerator()
    let words = (0..<8_000_000).map { _ in generator.next() }
    try words.withUnsafeBytes { Data($0) }.write(to: input)
    let out = try folder()
    let task = Task {
        try await Convert.run(.tool(.makeZip, ToolSettings()), inputs: [input], into: out)
    }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: ConvertError.cancelled) { try await task.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [])
}

// MARK: - Jobs with several files

/// Runs a job on three pictures and cancels it once `finished` of them are done.
private func cancelJob(_ job: Job, inputs: [URL], into out: URL, after finished: Int) async -> (any Error)? {
    let (reached, signal) = AsyncStream.makeStream(of: Void.self)
    let gate = DispatchSemaphore(value: 0)
    let once = Counter()
    let task = Task {
        defer { signal.finish() }
        _ = try await Convert.run(job, inputs: inputs, into: out) { fraction in
            if fraction * Double(inputs.count) > Double(finished) + 0.001, once.next() == 1 {
                signal.yield()
                gate.wait()
            }
        }
    }
    for await _ in reached { break }
    task.cancel()
    gate.signal()
    do {
        try await task.value
        return nil
    } catch {
        return error
    }
}

private func threePictures() throws -> [URL] {
    let dir = try folder()
    return try (1...3).map { number in
        let url = dir.appendingPathComponent("picture \(number).png")
        try makePicture(.png, at: url)
        return url
    }
}

@Test(arguments: [Job.convert(to: .jpeg), .convert(to: .pdf), .tool(.resize, ToolSettings())])
func aCanceledJobRemovesTheFilesItAlreadyMade(job: Job) async throws {
    let out = try folder()
    let kept = out.appendingPathComponent("picture 1.jpg")
    try Data("mine".utf8).write(to: kept)
    let error = await cancelJob(job, inputs: try threePictures(), into: out, after: 1)
    #expect(error as? ConvertError == .cancelled)
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["picture 1.jpg"])
    #expect(try Data(contentsOf: kept) == Data("mine".utf8))
}

@Test(arguments: [Job.convert(to: .jpeg), .tool(.resize, ToolSettings())])
func aFailedJobRemovesTheFilesItAlreadyMade(job: Job) async throws {
    let out = try folder()
    var inputs = try threePictures()
    try Data("not a picture".utf8).write(to: inputs[2])
    await #expect(throws: (any Error).self) { try await Convert.run(job, inputs: inputs, into: out) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [])
    inputs.removeLast()
    #expect(try await Convert.run(job, inputs: inputs, into: out).outputs.count == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).count == 2)
}
