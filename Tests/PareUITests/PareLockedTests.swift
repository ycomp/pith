import Testing
import Foundation
import PDFKit
@testable import PareUI

@MainActor
@Test func aLockedPDFShowsWhyInsteadOfSayingItFits() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("PareLockedTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("locked.pdf")
    let document = PDFDocument()
    document.insert(PDFPage(), at: 0)
    try #require(document.write(to: source, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]))

    let model = PareModel(root: root.appendingPathComponent("model"))
    await model.importFiles([source])

    #expect(model.notice == "This PDF is locked.")
    #expect(model.file == nil)
    #expect(!model.alreadyFits)
}
