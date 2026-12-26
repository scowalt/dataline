import Foundation
import Testing
@testable import DatalineInstaller

@Suite(.serialized)
final class PlacementTests {
    struct Stopped: Error {}

    let files = FileManager.default
    let root: URL
    let folder: URL

    init() throws {
        root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        folder = root.appendingPathComponent("Applications")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? files.removeItem(at: root)
    }

    func makeApp(_ marker: String, in parent: URL, id: String = AppOnDisk.bundleID, bytes: Int = 0) throws -> URL {
        let app = parent.appendingPathComponent(AppOnDisk.fileName)
        let contents = app.appendingPathComponent("Contents")
        try files.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/dataline").path)
        let info: NSDictionary = [
            "CFBundleIdentifier": id, "CFBundleShortVersionString": marker,
            "CFBundleExecutable": "dataline", "CFBundlePackageType": "APPL",
        ]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        if bytes > 0 { try Data(repeating: 7, count: bytes).write(to: contents.appendingPathComponent("z")) }
        return app
    }

    func marker(in folder: URL) -> String? {
        let plist = folder.appendingPathComponent("\(AppOnDisk.fileName)/Contents/Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String
    }

    func names(in folder: URL) throws -> [String] {
        try files.contentsOfDirectory(atPath: folder.path)
    }

    func run(_ tool: String, _ arguments: String...) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(tool) \(arguments)")
        return String(decoding: data, as: UTF8.self)
    }

    @Test func aFirstInstallCreatesTheFolderAndDropsTheQuarantineFlag() async throws {
        let source = try makeApp("new", in: root)
        _ = try run("/usr/bin/xattr", "-r", "-w", "com.apple.quarantine", "0083;00000000;Safari;", source.path)
        let own = root.appendingPathComponent("home/Applications")
        try files.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
        let place = Placement(folder: own)
        #expect(place.canChange)

        try await place.put(source, isIntact: { _ in true }, beforeSwap: {})

        #expect(marker(in: own) == "new")
        #expect(try names(in: own) == [AppOnDisk.fileName])
        #expect(try !run("/usr/bin/xattr", "-r", place.app.path).contains("com.apple.quarantine"))
    }

    @Test func anUpdateReplacesTheWholeAppAndClearsWhatAnInterruptedOneLeft() async throws {
        let source = try makeApp("new", in: root)
        let old = try makeApp("old", in: folder)
        try Data().write(to: old.appendingPathComponent("Contents/only-in-old"))
        let leftover = folder.appendingPathComponent(".Install dataline interrupted")
        try files.createDirectory(at: leftover, withIntermediateDirectories: false)
        _ = try makeApp("half", in: leftover)

        try await Placement(folder: folder).put(source, isIntact: { _ in true }, beforeSwap: {
            #expect(marker(in: folder) == "old")
        })

        #expect(marker(in: folder) == "new")
        #expect(!files.fileExists(atPath: old.appendingPathComponent("Contents/only-in-old").path))
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func aCopyThatFailsHalfwayLeavesTheOldApp() async throws {
        let source = try makeApp("new", in: root)
        let unreadable = source.appendingPathComponent("Contents/z")
        try Data("z".utf8).write(to: unreadable)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        _ = try makeApp("old", in: folder)

        await #expect(throws: (any Error).self) {
            try await Placement(folder: self.folder).put(source, isIntact: { _ in true }, beforeSwap: { Issue.record("quit") })
        }

        #expect(marker(in: folder) == "old")
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func aDamagedCopyLeavesTheOldApp() async throws {
        let source = try makeApp("new", in: root)
        _ = try makeApp("old", in: folder)

        await #expect(throws: Problem.damagedDownload) {
            try await Placement(folder: self.folder).put(source, isIntact: { _ in false }, beforeSwap: { Issue.record("quit") })
        }

        #expect(marker(in: folder) == "old")
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func aDatalineThatWillNotQuitLeavesTheOldApp() async throws {
        let source = try makeApp("new", in: root)
        _ = try makeApp("old", in: folder)

        await #expect(throws: Stopped.self) {
            try await Placement(folder: self.folder).put(source, isIntact: { _ in true }, beforeSwap: { throw Stopped() })
        }

        #expect(marker(in: folder) == "old")
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func aFullDiskLeavesTheOldApp() async throws {
        let image = root.appendingPathComponent("small.dmg").path
        let disk = root.appendingPathComponent("disk")
        _ = try run("/usr/bin/hdiutil", "create", "-size", "8m", "-fs", "HFS+", "-volname", "small", image)
        _ = try run("/usr/bin/hdiutil", "attach", image, "-nobrowse", "-mountpoint", disk.path)
        defer { _ = try? run("/usr/bin/hdiutil", "detach", "-force", disk.path) }
        let source = try makeApp("new", in: root, bytes: 12_000_000)
        _ = try makeApp("old", in: disk)

        await #expect(throws: Problem.noSpace) {
            try await Placement(folder: disk).put(source, isIntact: { _ in true }, beforeSwap: { Issue.record("quit") })
        }

        #expect(marker(in: disk) == "old")
        #expect(try names(in: disk).filter { $0.contains("dataline") } == [AppOnDisk.fileName])
    }

    @Test func aFolderOrAnAppThatCannotBeWrittenCannotBeChanged() throws {
        let place = Placement(folder: folder)
        #expect(place.canChange)
        let app = try makeApp("old", in: folder)
        #expect(place.canChange)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.path)
        #expect(!place.canChange)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(!place.canChange)
    }

    @Test(arguments: ["folder", "file", "iPhone app", "dead symlink", "unreadable Info.plist"])
    func whatIsNotDatalineIsNeverReplaced(kind: String) async throws {
        let app = folder.appendingPathComponent(AppOnDisk.fileName)
        switch kind {
        case "folder":
            try files.createDirectory(at: app, withIntermediateDirectories: false)
            try Data("mine".utf8).write(to: app.appendingPathComponent("notes.txt"))
        case "file":
            try Data("mine".utf8).write(to: app)
        case "iPhone app":
            let inner = app.appendingPathComponent("Wrapper/Other.app")
            try files.createDirectory(at: inner, withIntermediateDirectories: true)
            try (["CFBundleIdentifier": "com.example.phone"] as NSDictionary).write(to: inner.appendingPathComponent("Info.plist"))
            try files.createSymbolicLink(atPath: app.appendingPathComponent("WrappedBundle").path, withDestinationPath: "Wrapper/Other.app")
        case "dead symlink":
            try files.createSymbolicLink(atPath: app.path, withDestinationPath: "/nowhere/dataline.app")
        default:
            try Data("not a plist".utf8).write(to: makeApp("1.0", in: folder).appendingPathComponent("Contents/Info.plist"))
        }
        #expect(AppOnDisk(url: app).found(signedBy: "ABCDE12345") == .unrelated)
        let before = try run("/usr/bin/find", folder.path, "-ls")
        let source = try makeApp("new", in: root)

        await #expect(throws: Problem.couldNotInstall) {
            try await Placement(folder: self.folder).put(source, isIntact: { _ in true }, beforeSwap: {})
        }

        #expect(try run("/usr/bin/find", app.path, "-ls").split(separator: "\n").allSatisfy { before.contains($0) })
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func aCopyThatChangesWhileTheOldAppQuitsIsNotSwappedIn() async throws {
        let source = try makeApp("new", in: root)
        _ = try makeApp("old", in: folder)
        func version(of app: URL) -> String? {
            NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }

        await #expect(throws: Problem.damagedDownload) {
            try await Placement(folder: self.folder).put(source, isIntact: { version(of: $0) == "new" }, beforeSwap: {
                let stage = try #require(try self.names(in: self.folder).first { $0 != AppOnDisk.fileName })
                let staged = self.folder.appendingPathComponent("\(stage)/\(AppOnDisk.fileName)/Contents/Info.plist")
                try (["CFBundleShortVersionString": "changed"] as NSDictionary).write(to: staged)
            })
        }

        #expect(marker(in: folder) == "old")
        #expect(try names(in: folder) == [AppOnDisk.fileName])
    }

    @Test func whatIsInTheFolderIsRecognised() throws {
        let team = "ABCDE12345"
        let app = AppOnDisk(url: folder.appendingPathComponent(AppOnDisk.fileName))
        #expect(app.found(signedBy: team) == .nothing)

        _ = try makeApp("1.0", in: folder)
        #expect(app.found(signedBy: team) == .broken)
        #expect(app.carried(signedBy: team) == .damaged)

        _ = try run("/usr/bin/codesign", "--force", "--sign", "-", app.url.path)
        #expect(app.found(signedBy: team) == .signedByAnotherStore)
        #expect(app.carried(signedBy: team) == .damaged)

        try Data("changed".utf8).write(to: app.url.appendingPathComponent("Contents/MacOS/dataline"))
        #expect(app.found(signedBy: team) == .broken)

        try files.removeItem(at: app.url)
        _ = try makeApp("1.0", in: folder, id: "com.example.other")
        #expect(app.found(signedBy: team) == .unrelated)
    }
}
