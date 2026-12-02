import DatalineUI
import SwiftUI

@main
struct DatalineApp: App {
    @State private var model = AppModel(platform: .iOS, arguments: ProcessInfo.processInfo.arguments)
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView(model: model)
                .task { await model.watchNetwork() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.checkIfOlder(than: 5) } }
                }
        }
    }
}
