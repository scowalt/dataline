import AppKit
import DatalineInstaller
import os

@main
final class Updater: NSObject, NSXPCListenerDelegate {
    static func main() {
        let listener = NSXPCListener.service()
        let delegate = Updater()
        listener.delegate = delegate
        withExtendedLifetime(delegate) { listener.resume() }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(Download.requirement(Download.app))
        connection.exportedInterface = NSXPCInterface(with: UpdateService.self)
        connection.remoteObjectInterface = NSXPCInterface(with: UpdateGate.self)
        let check = Check()
        connection.exportedObject = check
        connection.invalidationHandler = { check.finished.notify(queue: .global()) { exit(0) } }
        connection.resume()
        return true
    }
}

private final class Check: NSObject, UpdateService, Sendable {
    private let log = Logger(subsystem: Download.app, category: "updates")

    let finished = DispatchGroup()

    func check(reply: @escaping @Sendable (UpdateResult) -> Void) {
        guard let client = NSXPCConnection.current() else { return reply(.failed) }
        finished.enter()
        Task {
            defer { finished.leave() }
            do {
                try await run(client)
                reply(.completed)
            } catch is CancellationError {
                reply(.deferred)
            } catch {
                log.error("Update not installed: \(String(describing: error))")
                reply(.failed)
            }
        }
    }

    private func run(_ client: NSXPCConnection) async throws {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let version = try installedVersion(app, client: client)
        guard let current = AppVersion(version) else { throw Problem.damagedDownload }
        let feed = ReleaseFeed()
        let metadata = try await feed.fetch(UpdateRelease.feed, limit: 512 * 1024)
        guard let update = try UpdateRelease(metadata: metadata, installed: current) else { return }
        guard await quiet(client) else { throw CancellationError() }
        let data = try await feed.fetch(update.url, limit: update.size)
        try update.verify(data)
        let files = FileManager.default
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        let archive = work.appendingPathComponent("dataline.aar")
        try data.write(to: archive, options: .withoutOverwriting)
        let stage = work.appendingPathComponent("dataline.payload")
        try UpdateArchive.unpack(archive, into: stage)
        try await OneAtATime.installation.run {
            let exchange = UpdateExchange(installed: app, candidate: stage)
            let installed = try await exchange.perform(
                validate: { original, candidate in
                    guard try self.installedVersion(original, client: client) == version,
                          try AppOnDisk(url: candidate).verifiedVersion(team: Download.team, service: Download.service) == update.version
                    else { throw Problem.damagedDownload }
                },
                ready: { await self.quiet(client) },
                relaunch: { try await self.relaunch(app, client: client) }
            )
            guard installed else { throw CancellationError() }
        }
    }

    private func installedVersion(_ app: URL, client: NSXPCConnection) throws -> String {
        let folders = [FileManager.SearchPathDomainMask.localDomainMask, .userDomainMask].flatMap {
            FileManager.default.urls(for: .applicationDirectory, in: $0)
        }
        guard folders.contains(where: { Placement(folder: $0).app.path == app.path }),
              app.resolvingSymlinksInPath().path == app.path,
              Bundle.main.bundleURL.resolvingSymlinksInPath().path == app.appendingPathComponent("Contents/XPCServices/\(Download.service).xpc").path,
              Placement(folder: app.deletingLastPathComponent()).canChange,
              let host = NSRunningApplication(processIdentifier: client.processIdentifier),
              host.bundleURL?.path == app.path,
              host.executableURL?.path == app.appendingPathComponent("Contents/MacOS/dataline").path,
              NSRunningApplication.runningApplications(withBundleIdentifier: Download.app).count == 1
        else { throw Problem.couldNotInstall }
        let version = try AppOnDisk(url: app).verifiedVersion(team: Download.team, service: Download.service)
        guard version == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { throw Problem.damagedDownload }
        return version
    }

    private func quiet(_ client: NSXPCConnection) async -> Bool {
        await withCheckedContinuation { result in
            let gate = client.remoteObjectProxyWithErrorHandler { _ in result.resume(returning: false) } as! UpdateGate
            gate.isQuiet { result.resume(returning: $0) }
        }
    }

    private func relaunch(_ app: URL, client: NSXPCConnection) async throws -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.createsNewApplicationInstance = true
        configuration.environment = [Download.previousProcess: String(client.processIdentifier)]
        let next = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        let pid = next.processIdentifier
        guard next.bundleURL?.path == app.path, pid != client.processIdentifier else { throw Problem.couldNotOpen }
        let handover: UpdateResult = await withCheckedContinuation { result in
            let gate = client.remoteObjectProxyWithErrorHandler { _ in
                let exited = getpgid(client.processIdentifier) == -1 && errno == ESRCH
                result.resume(returning: exited ? .completed : .failed)
            } as! UpdateGate
            gate.handOver(to: pid) { result.resume(returning: $0) }
        }
        switch handover {
        case .completed: return true
        case .deferred: return false
        case .failed: throw Problem.couldNotOpen
        }
    }
}
