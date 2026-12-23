import Foundation

/// The scripted demo run: pick the demo clip, choose Discord, shrink, hold on
/// the finished sentence.
@MainActor
public enum PareDemo {
    public static func autoplay(model: PareModel) async {
        try? await Task.sleep(for: .milliseconds(350))
        await model.waitForDemoFiles()
        await model.openDocumentFile(named: "Coast drive.mov")
        try? await Task.sleep(for: .milliseconds(650))
        model.selectTarget(named: "Discord")
        try? await Task.sleep(for: .milliseconds(450))
        model.shrink()

        // The finished sentence is the screenshot; wait for the job, then hold.
        while model.isRunning {
            try? await Task.sleep(for: .milliseconds(200))
        }
        if case .failed = model.phase { return }
    }
}
