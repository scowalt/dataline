import AppKit
import DatalineCore
import DatalineUI
import SwiftUI

@main
struct DatalineMacApp: App {
    @State private var model = AppModel(platform: .macOS, arguments: ProcessInfo.processInfo.arguments)

    #if DEBUG
    init() {
        HeadlessWatch.startIfAsked(ProcessInfo.processInfo.arguments)
    }
    #endif

    var body: some Scene {
        Window("dataline", id: "main") {
            home.onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        MenuBarExtra {
            home
        } label: {
            Image(systemName: symbol)
                .task { await model.watchNetwork() }
                .task { await refreshEveryMinute() }
        }
        .menuBarExtraStyle(.window)
    }

    var home: some View {
        HomeView(model: model)
            .frame(width: 380)
            .onAppear { Task { await model.checkIfOlder(than: 10) } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.checkIfOlder(than: 5) }
            }
    }

    var symbol: String {
        switch model.verdict {
        case nil: "wifi"
        case .working: "wifi"
        case .slow: "wifi.exclamationmark"
        case .signInNeeded: "key.fill"
        case .offline: "wifi.slash"
        default: "exclamationmark.triangle.fill"
        }
    }

    func refreshEveryMinute() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            await model.check()
        }
    }
}
