import Foundation
import Testing
@testable import DatalineInstaller

struct UpdateArchiveTests {
    @Test(arguments: [false, true])
    func onlyRestoresRegularFilesInsideContents(link: Bool) throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let original = folder.appendingPathComponent("original")
        let contents = original.appendingPathComponent("Contents")
        let archive = folder.appendingPathComponent("update.aar")
        let stage = folder.appendingPathComponent("stage")
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let source = contents.appendingPathComponent("data")
        if link {
            try files.createSymbolicLink(at: source, withDestinationURL: folder)
        } else {
            try Data([3, 1]).write(to: source)
        }
        let pack = Process()
        pack.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
        pack.arguments = ["archive", "-a", "raw", "-t", "1", "-d", original.path, "-o", archive.path]
        try pack.run()
        pack.waitUntilExit()
        try #require(pack.terminationStatus == 0)
        if link {
            #expect(throws: Problem.damagedDownload) { try UpdateArchive.unpack(archive, into: stage) }
        } else {
            try UpdateArchive.unpack(archive, into: stage)
            #expect(try Data(contentsOf: stage.appendingPathComponent("Contents/data")) == Data([3, 1]))
        }
    }
}
