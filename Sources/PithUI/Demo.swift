import SwiftUI
import PithCore
import PithEngine

#if os(iOS)
/// Scripted demo used for recordings. Runs real conversions on code-made files.
@MainActor
public enum PithDemo {
    public static func autoplay(model: PithModel) {
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await model.importSamplePhoto()
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            model.run(.convert(to: .jpeg))
            // Wait for the job to finish.
            while true {
                if case .done = model.phase { break }
                if case .failed = model.phase { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            // Hold the finished screen long enough for a screenshot.
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            model.close()
        }
    }
}
#else
@MainActor
public enum PithDemo {
    public static func autoplay(model: PithModel) {}
}
#endif
