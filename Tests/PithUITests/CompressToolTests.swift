import Foundation
import PithCore
import Testing
@testable import PithUI

@MainActor
@Test func compressIsOnlyOfferedWherePicturesCanAimAtASize() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kiln-tools-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let model = PithModel(root: root)

    func tools(_ format: Format) -> [Tool] {
        let url = root.appendingPathComponent("a.\(format.fileExtension)")
        model.selection = [PickedFile(url: url, name: url.lastPathComponent, format: format, bytes: 1, detail: "")]
        return model.tools()
    }

    #expect(!tools(.png).contains(.compress))
    #expect(tools(.jpeg).contains(.compress))
    #expect(tools(.heic).contains(.compress))
    #expect(tools(.pdf).contains(.compress))
}
