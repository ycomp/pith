import CoreGraphics
import Foundation
import PDFKit
import PithCore
import Testing
@testable import PithUI

/// A 300 by 400 page with the given crop box, written by hand because PDFKit won't write a broken one.
/// The bottom left quarter is red, the rest is white.
private func makePDF(at url: URL, cropBox: String) throws {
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

/// A crop is shown as a viewer shows it. An empty crop, or one outside the page, shows the whole page.
@Test(arguments: [("[0 0 120 90]", 120.0 / 90), ("[0 0 0 0]", 300.0 / 400), ("[1000 1000 1100 1100]", 300.0 / 400)])
func thePreviewShowsThePageAViewerShows(cropBox: String, shape: Double) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: url) }
    try makePDF(at: url, cropBox: cropBox)
    let image = try #require(await ThumbnailLoader.load(for: url, kind: .pdf, maxSize: CGSize(width: 240, height: 240)))
    #expect(image.width > 50 && image.height > 50)
    #expect(abs(Double(image.width) / Double(image.height) - shape) < 0.03, "\(image.width) by \(image.height)")
}
