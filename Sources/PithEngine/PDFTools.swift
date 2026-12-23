import Foundation
import PithCore
import PDFKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public struct PDFTools: Sendable {
    public init() {}

    public func pageCount(_ pdf: URL) throws -> Int {
        try open(pdf).pageCount
    }

    public func merge(_ inputs: [URL], output: URL, progress: ProgressHandler? = nil) async throws {
        try await run {
            let merged = PDFDocument()
            var total = 0
            var docs: [PDFDocument] = []
            for url in inputs {
                let doc = try open(url)
                docs.append(doc)
                total += doc.pageCount
            }
            var done = 0
            for doc in docs {
                for i in 0..<doc.pageCount {
                    try checkNotCancelled()
                    merged.insert(try page(i, of: doc), at: merged.pageCount)
                    done += 1
                    if total > 0 { progress?(Double(done) / Double(total)) }
                }
            }
            try writeUnlessCancelled(to: output) { temp in
                guard merged.write(to: temp) else {
                    throw ConvertError.failed("couldn't write the merged PDF")
                }
            }
        }
    }

    public func split(_ input: URL, into folder: URL, progress: ProgressHandler? = nil) async throws -> [URL] {
        try await run {
            let doc = try open(input)
            let count = doc.pageCount
            return try allOrNothing { urls in
                for i in 0..<count {
                    let single = PDFDocument()
                    single.insert(try page(i, of: doc), at: 0)
                    let url = unusedURL(for: input, page: i + 1, format: .pdf, in: folder)
                    try writeUnlessCancelled(to: url) { temp in
                        guard single.write(to: temp) else {
                            throw ConvertError.failed("couldn't write page \(i + 1)")
                        }
                    }
                    urls.append(url)
                    progress?(Double(i + 1) / Double(count))
                }
            }
        }
    }

    public func keepPages(_ input: URL, pages: [Int], output: URL) async throws {
        guard !pages.isEmpty else {
            throw ConvertError.unsupported("Pick at least one page.")
        }
        try await run {
            let doc = try open(input)
            let out = PDFDocument()
            for index in pages {
                guard index >= 0, index < doc.pageCount, let page = doc.page(at: index) else {
                    throw ConvertError.failed("page \(index + 1) is missing")
                }
                out.insert(page, at: out.pageCount)
            }
            try writeUnlessCancelled(to: output) { temp in
                guard out.write(to: temp) else {
                    throw ConvertError.failed("couldn't write the PDF")
                }
            }
        }
    }

    public func pagesToImages(_ input: URL, format: Format, scale: CGFloat = 2, into folder: URL, progress: ProgressHandler? = nil) async throws -> [URL] {
        guard format == .png || format == .jpeg else {
            throw ConvertError.unsupported("This phone can't make \(format.displayName) files.")
        }
        return try await run {
            let doc = try open(input)
            let count = doc.pageCount
            return try allOrNothing { urls in
                for i in 0..<count {
                    try checkNotCancelled()
                    let image = try render(page: page(i, of: doc), scale: scale)
                    let url = unusedURL(for: input, page: i + 1, format: format, in: folder)
                    try writeUnlessCancelled(to: url) { temp in
                        try writeImage(image, format: format, to: temp)
                    }
                    urls.append(url)
                    progress?(Double(i + 1) / Double(count))
                }
            }
        }
    }

    public func text(_ input: URL, progress: ProgressHandler? = nil) async throws -> String {
        try await run {
            let doc = try open(input)
            let count = doc.pageCount
            var parts: [String] = []
            let reader = TextReader()
            for i in 0..<count {
                try checkNotCancelled()
                let page = try page(i, of: doc)
                var pageText = page.string ?? ""
                if pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let image = try render(page: page, scale: 2)
                    pageText = (try? await reader.text(in: image)) ?? ""
                }
                parts.append(pageText)
                if count > 0 { progress?(Double(i + 1) / Double(count)) }
            }
            try checkNotCancelled()
            return parts.joined(separator: "\n\n")
        }
    }

    public func imagesToPDF(_ images: [URL], pageSize: CGSize? = nil, margin: CGFloat = 0, output: URL, progress: ProgressHandler? = nil) async throws {
        try await run {
            try writeUnlessCancelled(to: output) { temp in
                var firstBox = CGRect(x: 0, y: 0, width: 595, height: 842)
                guard let consumer = CGDataConsumer(url: temp as CFURL),
                      let ctx = CGContext(consumer: consumer, mediaBox: &firstBox, nil) else {
                    throw ConvertError.failed("couldn't write PDF")
                }
                let total = images.count
                for (index, url) in images.enumerated() {
                    try checkNotCancelled()
                    guard let image = OrientedImage.load(url) else {
                        throw ConvertError.unreadable(url.lastPathComponent)
                    }
                    let iw = CGFloat(image.width), ih = CGFloat(image.height)
                    var box: CGRect
                    var drawRect: CGRect
                    if let size = pageSize {
                        box = CGRect(x: 0, y: 0, width: size.width, height: size.height)
                        let availW = max(size.width - margin * 2, 1)
                        let availH = max(size.height - margin * 2, 1)
                        let scale = min(availW / iw, availH / ih)
                        let dw = iw * scale, dh = ih * scale
                        drawRect = CGRect(x: (size.width - dw) / 2, y: (size.height - dh) / 2, width: dw, height: dh)
                    } else {
                        box = CGRect(x: 0, y: 0, width: iw, height: ih)
                        drawRect = box
                    }
                    ctx.beginPDFPage(pageInfo(box))
                    ctx.draw(image, in: drawRect)
                    ctx.endPDFPage()
                    if total > 0 { progress?(Double(index + 1) / Double(total)) }
                }
                ctx.closePDF()
            }
        }
    }

    public func compress(_ input: URL, output: URL, progress: ProgressHandler? = nil) async throws {
        try await run {
            let doc = try open(input)
            try writeUnlessCancelled(to: output) { temp in
                var firstBox = CGRect(x: 0, y: 0, width: 595, height: 842)
                guard let consumer = CGDataConsumer(url: temp as CFURL),
                      let ctx = CGContext(consumer: consumer, mediaBox: &firstBox, nil) else {
                    throw ConvertError.failed("couldn't write PDF")
                }
                let count = doc.pageCount
                for i in 0..<count {
                    try checkNotCancelled()
                    let page = try page(i, of: doc)
                    let image = try render(page: page, scale: 1.5)
                    let box = CGRect(origin: .zero, size: shownSize(of: page))
                    ctx.beginPDFPage(pageInfo(box))
                    ctx.draw(image, in: box)
                    ctx.endPDFPage()
                    progress?(Double(i + 1) / Double(count))
                }
                ctx.closePDF()
            }
        }
    }

    // MARK: - Helpers

    private func open(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        // A PDF with only an owner password opens unlocked; this is one that needs a password to read.
        guard !doc.isLocked else {
            throw ConvertError.unsupported("This PDF is locked.")
        }
        return doc
    }

    private func page(_ index: Int, of doc: PDFDocument) throws -> PDFPage {
        guard let page = doc.page(at: index) else {
            throw ConvertError.failed("page \(index + 1) can't be read")
        }
        return page
    }

    /// The page's size the way a viewer shows it, with its crop and rotation applied.
    private func shownSize(of page: PDFPage) -> CGSize {
        let size = page.bounds(for: page.shownBox).size
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    /// Removes the files already made when a later one fails or the job is canceled.
    private func allOrNothing(_ work: (inout [URL]) throws -> Void) throws -> [URL] {
        var urls: [URL] = []
        do {
            try work(&urls)
            try checkNotCancelled()
        } catch {
            for url in urls { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        return urls
    }

    /// Core Graphics reads a page's size only as the raw bytes of a rectangle.
    private func pageInfo(_ box: CGRect) -> CFDictionary {
        var box = box
        let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        return [kCGPDFContextMediaBox as String: data] as CFDictionary
    }

    /// A name for one page's file that doesn't replace anything already in the folder.
    private func unusedURL(for input: URL, page: Int, format: Format, in folder: URL) -> URL {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let name = Naming.outputName(for: input.lastPathComponent, format: format, suffix: " page \(page)", existing: Set(names))
        return folder.appendingPathComponent(name)
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await offThread(work)
    }

    /// Draws the page with PDFKit, which applies the crop and rotation and includes
    /// notes, signatures and filled form fields.
    private func render(page: PDFPage, scale: CGFloat) throws -> CGImage {
        let box = shownSize(of: page)
        let s = scale.isFinite && scale > 0 ? scale : 2
        let w = max(1, Int((box.width * s).rounded()))
        let h = max(1, Int((box.height * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ConvertError.failed("couldn't render the page")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        page.draw(with: page.shownBox, to: ctx)
        guard let image = ctx.makeImage() else {
            throw ConvertError.failed("couldn't render the page")
        }
        return image
    }

    private func writeImage(_ image: CGImage, format: Format, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ConvertError.failed("couldn't write \(format.displayName)")
        }
        var props: [CFString: Any] = [:]
        if format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ConvertError.failed("couldn't write \(format.displayName)")
        }
    }
}

public enum PageSize {
    public static let a4 = CGSize(width: 595, height: 842)
    public static let letter = CGSize(width: 612, height: 792)
}

extension PDFPage {
    /// The box a viewer shows: the crop, or the whole page when the crop is empty or lies outside the page.
    public var shownBox: PDFDisplayBox {
        bounds(for: .cropBox).isEmpty ? .mediaBox : .cropBox
    }
}
