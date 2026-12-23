import Testing
import Foundation
@testable import PareUI

/// A fresh root per test, so each model starts with an empty recents.json.
@MainActor
private func temporaryRoot() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("PareRecentsTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
@Test func recentsPersistNewestFirst() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("first.jpg")
    let second = root.appendingPathComponent("second.jpg")
    try Data([1]).write(to: first)
    try Data([2]).write(to: second)

    let model = PareModel(root: root)
    #expect(model.recents.isEmpty)
    model.recordRecent(PareRecent(name: "First", kind: .image, beforeBytes: 2_000_000,
                                  afterBytes: 400_000, targetName: "Discord", outputURL: first))
    model.recordRecent(PareRecent(name: "Second", kind: .image, beforeBytes: 3_000_000,
                                  afterBytes: 500_000, targetName: "Email", outputURL: second))

    let reloaded = PareModel(root: root)
    #expect(reloaded.recents.map(\.name) == ["Second", "First"])
    #expect(reloaded.recents.first?.beforeBytes == 3_000_000)
    #expect(reloaded.recents.first?.outputURL == second)
}

@MainActor
@Test func recentsDropEntriesWhoseOutputIsGone() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let live = root.appendingPathComponent("live.jpg")
    let gone = root.appendingPathComponent("gone.jpg")
    try Data([1]).write(to: live)

    let model = PareModel(root: root)
    model.recordRecent(PareRecent(name: "Live", kind: .image, beforeBytes: 1_000_000,
                                  afterBytes: 200_000, targetName: "Slack", outputURL: live))
    model.recordRecent(PareRecent(name: "Gone", kind: .pdf, beforeBytes: 4_000_000,
                                  afterBytes: 800_000, targetName: "Mail", outputURL: gone))

    let reloaded = PareModel(root: root)
    #expect(reloaded.recents.map(\.name) == ["Live"])
}
