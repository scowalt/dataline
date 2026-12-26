import AppKit
import DatalineUI
import Observation

@Observable
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let calls = CallSharing(arguments: ProcessInfo.processInfo.arguments)
    #if DIRECT_DOWNLOAD
    var showsMenu = DownloadUpdates.previous == nil
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-appearance"), arguments.indices.contains(index + 1) {
            NSApp.appearance = NSAppearance(named: arguments[index + 1] == "dark" ? .darkAqua : .aqua)
        }
        HeadlessWatch.startIfAsked(arguments, calls: calls)
        #endif
        #if DIRECT_DOWNLOAD
        Task { await DownloadUpdates(calls: calls).start { self.showsMenu = true } }
        #else
        calls.start()
        #endif
        if openedAtLogin {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true {
                    window.close()
                }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(calls.open)
    }

    private var openedAtLogin: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-atLogin") { return true }
        #endif
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
