import Foundation
import PithCore
import PithEngine
import Testing
@testable import PithUI

@MainActor
@Test func tryAgainRepeatsTheJobThatFailed() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kiln-retry-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let model = PithModel(root: root)
    let missing = root.appendingPathComponent("missing.pdf")
    model.selection = [PickedFile(url: missing, name: "missing.pdf", format: .pdf, bytes: 1, detail: "")]

    func failed() async throws {
        for _ in 0..<500 {
            if case .failed = model.phase { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the job never failed")
    }

    // The file screen's own convert fails first, then a tool started on another screen.
    model.run(.convert(to: .png))
    try await failed()
    let split = Job.tool(.split, ToolSettings())
    model.run(split)
    try await failed()

    model.retry()
    guard case .running = model.phase else { Issue.record("Try again did nothing"); return }
    #expect(model.runningJob == split)
    try await failed()

    // Nothing failed on this screen any more, so there is nothing to repeat.
    model.phase = .choosing
    model.retry()
    #expect(model.phase == .choosing)
}
