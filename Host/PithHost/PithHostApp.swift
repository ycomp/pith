import SwiftUI
import PithUI

@main
struct PithHostApp: App {
    @State private var model: PithModel = {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Pith")
        let args = ProcessInfo.processInfo.arguments
        return PithModel(root: root, demo: args.contains("-PithDemo") || args.contains("-PithAutoplay"))
    }()

    var body: some Scene {
        WindowGroup {
            PithRootView(model: model)
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-PithAutoplay") { await PithDemo.autoplay(model: model) }
                    // Testing launch argument: -PithOpenFile <name in Documents> opens that file in the sheet.
                    if let name = UserDefaults.standard.string(forKey: "PithOpenFile") {
                        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        await model.importFiles(name.split(separator: ",").map { docs.appending(path: String($0)) })
                    }
                }
        }
    }
}
