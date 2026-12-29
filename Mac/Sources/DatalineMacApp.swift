import AppKit
import DatalineCore
import DatalineUI
import SwiftUI

@main
struct DatalineMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: MacAppDelegate
    @State private var model = AppModel(platform: .macOS, arguments: ProcessInfo.processInfo.arguments)

    private var calls: CallSharing { delegate.calls }

    var body: some Scene {
        Window("dataline", id: "main") {
            home.onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowResizability(.contentSize)
        #if DIRECT_DOWNLOAD
        .defaultLaunchBehavior(delegate.showsMenu ? .presented : .suppressed)
        #else
        .defaultLaunchBehavior(.presented)
        #endif
        .restorationBehavior(.disabled)

        menu.menuBarExtraStyle(.window)
    }

    private var menu: some Scene {
        #if DIRECT_DOWNLOAD
        if !delegate.showsMenu {
            return MenuBarExtra(isInserted: .constant(false)) { home } label: { menuLabel }
        }
        #endif
        return MenuBarExtra { home } label: { menuLabel }
    }

    @ViewBuilder
    private var menuLabel: some View {
        let label = MenuBarLabel(symbol: symbol, calls: calls)
            .task { await model.watchNetwork() }
            .task { await refreshEveryMinute() }
        #if DIRECT_DOWNLOAD
        if delegate.showsMenu { label }
        #else
        label
        #endif
    }

    var home: some View {
        HomeView(model: model, calls: calls)
            .frame(width: 380)
            .onAppear { Task { await model.checkIfOlder(than: 10) } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.checkIfOlder(than: 5) }
            }
    }

    var symbol: String {
        if calls.isInDrop { return "exclamationmark.triangle.fill" }
        return switch model.verdict {
        case nil: "wifi"
        case .working: "wifi"
        case .slow: "wifi.exclamationmark"
        case .signInNeeded, .vpnMayBlockSignIn: "key.fill"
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

struct MenuBarLabel: View {
    let symbol: String
    let calls: CallSharing
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: symbol)
            .onChange(of: calls.consent?.link, initial: true) { _, link in
                guard link != nil else { return }
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}
