/// Runs one clipboard read at a time, off the main thread, and drops a read that lands late.
@MainActor
public final class PasteGate {
    private var task: Task<Void, Never>?

    public init() {}

    /// `read` may block for seconds (another device, the paste prompt). `deliver` is skipped when
    /// `cancel()` was called or `isLate()` is true by the time `read` returns.
    /// Returns nil, and does nothing, while an earlier paste is still in flight.
    @discardableResult
    public func paste<Value: Sendable>(
        read: @escaping @Sendable () -> Value,
        isLate: @escaping @MainActor () -> Bool = { false },
        deliver: @escaping @MainActor (Value) async -> Void
    ) -> Task<Void, Never>? {
        guard task == nil else { return nil }
        let new = Task {
            defer { task = nil }
            let value = await Task.detached(priority: .userInitiated) { read() }.value
            guard !Task.isCancelled, !isLate() else { return }
            await deliver(value)
        }
        task = new
        return new
    }

    public func cancel() {
        task?.cancel()
    }
}
