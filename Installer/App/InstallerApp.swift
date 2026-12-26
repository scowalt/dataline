import AppKit
import DatalineInstaller
import os

@main
final class InstallerApp: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "com.scowalt.dataline.installer", category: "install")

    static func main() {
        let delegate = InstallerApp()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                #if DEBUG
                if let problem = DebugArguments.problemToShow { throw problem }
                #endif
                try await OneAtATime(lock: FileManager.default.temporaryDirectory.appendingPathComponent("com.scowalt.dataline.installer.lock"))
                    .run(install)
            } catch {
                log.error("\(String(describing: error), privacy: .public)")
                show(error as? Problem ?? .couldNotInstall)
            }
            NSApp.terminate(nil)
        }
    }

    private func install() async throws {
        let team = AppOnDisk.teamOfThisProcess()
        let carried = AppOnDisk(url: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/dataline.payload"))
        let plan = InstallPlan(
            macOS: ProcessInfo.processInfo.operatingSystemVersion,
            carried: carried.carried(signedBy: team),
            folders: applicationFolders.map { url in
                let place = Placement(folder: url)
                return Folder(url: url, canChange: place.canChange, found: AppOnDisk(url: place.app).found(signedBy: team))
            }
        )
        log.notice("\(String(describing: plan), privacy: .public)")
        switch plan {
        case .stop(let problem):
            throw problem
        case .openExisting(let folder):
            try await open(Placement(folder: folder).app)
        case .put(let folder):
            let place = Placement(folder: folder)
            let running = RunningDataline()
            do {
                try await place.put(
                    carried.url,
                    isIntact: { copy in team.map(AppOnDisk(url: copy).isDownload) ?? false },
                    beforeSwap: running.quit
                )
            } catch {
                await running.openAgain()
                throw error
            }
            try await open(place.app)
        }
    }

    private var applicationFolders: [URL] {
        #if DEBUG
        if let folders = DebugArguments.applicationFolders { return folders }
        #endif
        return [.localDomainMask, .userDomainMask].flatMap {
            FileManager.default.urls(for: .applicationDirectory, in: $0)
        }
    }

    private func open(_ app: URL) async throws {
        await takeLinks(to: app)
        do {
            try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } catch {
            log.error("open: \(String(describing: error), privacy: .public)")
            guard RunningDataline().isRunning(from: app) else { throw Problem.couldNotOpen }
        }
        await bringToFront(app)
    }

    private func bringToFront(_ openedBehindOtherWindows: URL) async {
        _ = try? await NSWorkspace.shared.openApplication(at: openedBehindOtherWindows, configuration: .init())
    }

    private func takeLinks(to app: URL) async {
        LSRegisterURL(app as CFURL, true)
        guard let link = URL(string: "dataline://link") else { return }
        let owner = NSWorkspace.shared.urlForApplication(toOpen: link)
        guard owner?.standardizedFileURL != app.standardizedFileURL else { return }
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "dataline")
        } catch {
            log.error("links: \(String(describing: error), privacy: .public)")
        }
    }

    private func show(_ problem: Problem) {
        let alert = NSAlert()
        alert.messageText = problem.title
        alert.informativeText = problem.whatToDo
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
