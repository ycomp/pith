import Testing
import Foundation
@testable import PareUI

@MainActor
@Test func shrinkRunsAgainAfterAFailure() {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("PareRetryTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let model = PareModel(root: root)
    model.file = PareFile(url: root.appendingPathComponent("missing.jpg"), name: "missing.jpg",
                          kind: .image, bytes: 500_000_000)
    model.phase = .failed("That didn’t work.")

    model.shrink()

    var running = false
    if case .running = model.phase { running = true }
    #expect(running)
}
