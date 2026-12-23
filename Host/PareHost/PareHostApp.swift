import Foundation
import SwiftUI
import PareUI

@main
struct PareHostApp: App {
    @State private var model: PareModel = {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Pare")
        let args = ProcessInfo.processInfo.arguments
        return PareModel(root: root, demo: args.contains("-PareDemo") || args.contains("-PareAutoplay"))
    }()

    var body: some Scene {
        WindowGroup {
            PareRootView(model: model)
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("-PareAutoplay") {
                        await PareDemo.autoplay(model: model)
                    } else {
                        // Launch arguments for testing, same shape as Kiln's: -PareOpenFile <name>,
                        // -PareTarget <name>, -ParePicker.
                        await model.waitForDemoFiles()
                        if let name = UserDefaults.standard.string(forKey: "PareOpenFile") {
                            await model.openDocumentFile(named: name)
                        }
                        if let target = UserDefaults.standard.string(forKey: "PareTarget") {
                            // Each hook gets its own frame, so the whole screen
                            // reflects it before the screenshot.
                            try? await Task.sleep(for: .milliseconds(250))
                            model.selectTarget(named: target)
                        }
                        if args.contains("-ParePicker") {
                            try? await Task.sleep(for: .milliseconds(300))
                            model.targetPickerOpen = true
                        }
                        // Testing launch argument: simctl can't tap, so -PareTapSuggestion 0
                        // loads the first suggestion into the sentence.
                        if args.contains("-PareTapSuggestion") {
                            await model.refreshSuggestions()
                            try? await Task.sleep(for: .milliseconds(300))
                            await model.loadSuggestion(at: UserDefaults.standard.integer(forKey: "PareTapSuggestion"))
                        }
                    }
                }
        }
    }
}
