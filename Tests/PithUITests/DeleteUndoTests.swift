import Foundation
import PithCore
import Testing
@testable import PithUI

@MainActor
struct DeleteUndoTests {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kiln-delete-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Outputs"), withIntermediateDirectories: true)
        return root
    }

    private func addRecent(to model: PithModel, root: URL) throws -> (RecentItem, URL) {
        let file = root.appendingPathComponent("Outputs/result.txt")
        try Data("result".utf8).write(to: file)
        let item = RecentItem(
            id: UUID(), date: Date(), title: "result.txt", summary: "Text",
            beforeBytes: 10, afterBytes: 6, outputs: ["result.txt"], kind: .other
        )
        model.recents = [item]
        return (item, file)
    }

    @Test func undoBringsTheFilesBack() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PithModel(root: root)
        let (item, file) = try addRecent(to: model, root: root)

        model.delete(item)
        #expect(model.recents.isEmpty)
        model.restore(item)

        #expect(model.recents.map(\.id) == [item.id])
        #expect(FileManager.default.fileExists(atPath: file.path))
        let relaunched = PithModel(root: root)
        #expect(relaunched.recents.map(\.id) == [item.id])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func purgeRemovesTheFiles() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PithModel(root: root)
        let (item, file) = try addRecent(to: model, root: root)

        model.delete(item)
        #expect(FileManager.default.fileExists(atPath: file.path))
        model.purge(item)

        #expect(!FileManager.default.fileExists(atPath: file.path))
        model.restore(item)
        #expect(model.recents.isEmpty)
    }

    @Test func nextLaunchRemovesLeftovers() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PithModel(root: root)
        let (item, file) = try addRecent(to: model, root: root)

        model.delete(item)
        let relaunched = PithModel(root: root)

        #expect(relaunched.recents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func toastExpiresAnOlderDeleteButNotAnUndoneOne() {
        let toasts = ToastCenter()
        var log: [String] = []
        toasts.show("Deleted", undo: { log.append("undo A") }, onExpire: { log.append("expire A") })
        toasts.show("Deleted", undo: { log.append("undo B") }, onExpire: { log.append("expire B") })
        toasts.performUndo()
        toasts.show("Copied")
        #expect(log == ["expire A", "undo B"])
    }
}
