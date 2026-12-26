import Foundation
import Testing
@testable import DatalineInstaller

struct UpdateReleaseTests {
    private let hash = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private func offer(_ tag: String = "v0.2.1", replacing from: String = "!", with to: String = "!") throws -> UpdateRelease? {
        let json = """
            {"tag_name":"\(tag)","draft":false,"prerelease":false,"assets":[
            {"name":"dataline.aar","state":"uploaded","size":3,"digest":"\(hash)",
            "browser_download_url":"https://github.com/scowalt/dataline/releases/download/\(tag)/dataline.aar"}]}
            """
        return try UpdateRelease(metadata: Data(json.replacingOccurrences(of: from, with: to).utf8), installed: AppVersion("0.2.0")!)
    }

    @Test func acceptsOnlyNewStableReleasesAndChecksBytes() throws {
        #expect(try offer("v0.2.0") == nil)
        #expect(try offer("v0.1.12") == nil)
        let release = try #require(try offer("v0.2.10"))
        #expect(release.version == "0.2.10")
        try release.verify(Data("abc".utf8))
        #expect(throws: Problem.damagedDownload) { try release.verify(Data("abc!".utf8)) }
        #expect(throws: Problem.damagedDownload) { try release.verify(Data("abd".utf8)) }
    }

    @Test(arguments: ["v0.2.1-rc1", "v0.2.01", "v0.2.-1", "0.2.1", "v1.0", "v1.2.3/other"])
    func rejectsUnexpectedTags(tag: String) {
        #expect(throws: Problem.damagedDownload) { try offer(tag) }
    }

    @Test func rejectsWrongSourcesAndUnboundedDownloads() {
        for (bad, replacement) in [("false", "true"), ("https", "http"), ("scowalt", "elsewhere"),
                                   ("uploaded", "uploading"), (".aar", ".zip"), ("\"size\":3", "\"size\":50000000")] {
            #expect(throws: Problem.damagedDownload) { try offer(replacing: bad, with: replacement) }
        }
    }
}
