import Foundation
import Testing
@testable import PithCore

/// A clipboard read that stays blocked until the test releases it.
private final class SlowBoard: Sendable {
    private let gate = DispatchSemaphore(value: 0)
    func release() { gate.signal() }
    func read() -> String {
        // The timeout turns a read on the wrong thread into a failure instead of a hang.
        gate.wait(timeout: .now() + 5) == .success ? "clip" : "timed out"
    }
}

@MainActor
private final class Screen {
    var opened: [String] = []
    var hasFile = false
}

@MainActor
@Suite struct PasteGateTests {
    @Test func pasteIsDeliveredOffTheMainThread() async {
        let gate = PasteGate()
        let screen = Screen()
        let task = gate.paste(read: { Thread.isMainThread }) { onMain in
            screen.opened.append(onMain ? "main" : "background")
        }
        await task?.value
        #expect(screen.opened == ["background"])
    }

    @Test func pasteAfterTheSheetClosedIsDropped() async {
        let gate = PasteGate()
        let board = SlowBoard()
        let screen = Screen()
        let task = gate.paste(read: { board.read() }) { screen.opened.append($0) }
        gate.cancel()
        board.release()
        await task?.value
        #expect(screen.opened.isEmpty)
    }

    @Test func pasteAfterAnotherFileOpenedIsDropped() async {
        let gate = PasteGate()
        let board = SlowBoard()
        let screen = Screen()
        let task = gate.paste(read: { board.read() }, isLate: { screen.hasFile }) { screen.opened.append($0) }
        screen.hasFile = true
        board.release()
        await task?.value
        #expect(screen.opened.isEmpty)
    }

    @Test func secondTapDoesNotPasteTwice() async {
        let gate = PasteGate()
        let board = SlowBoard()
        let screen = Screen()
        let first = gate.paste(read: { board.read() }) { screen.opened.append($0) }
        let second = gate.paste(read: { "second" }) { screen.opened.append($0) }
        #expect(second == nil)
        board.release()
        await first?.value
        #expect(screen.opened == ["clip"])
    }

    @Test func nextPasteWorksAfterADroppedOne() async {
        let gate = PasteGate()
        let screen = Screen()
        let first = gate.paste(read: { "old" }) { screen.opened.append($0) }
        gate.cancel()
        await first?.value
        let second = gate.paste(read: { "new" }) { screen.opened.append($0) }
        await second?.value
        #expect(screen.opened == ["new"])
    }
}
