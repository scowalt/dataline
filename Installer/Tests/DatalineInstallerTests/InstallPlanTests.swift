import Foundation
import Testing
@testable import DatalineInstaller

struct InstallPlanTests {
    let shared = URL(fileURLWithPath: "/Applications")
    let own = URL(fileURLWithPath: "/Users/someone/Applications")

    func plan(
        macOS: Int = 26,
        carried: CarriedApp = .intact(AppVersion("0.2.1")!),
        shared sharedApp: FoundApp = .nothing,
        sharedCanChange: Bool = true,
        own ownApp: FoundApp = .nothing,
        ownCanChange: Bool = true
    ) -> InstallPlan {
        InstallPlan(
            macOS: OperatingSystemVersion(majorVersion: macOS, minorVersion: 5, patchVersion: 0),
            carried: carried,
            folders: [
                Folder(url: shared, canChange: sharedCanChange, found: sharedApp),
                Folder(url: own, canChange: ownCanChange, found: ownApp),
            ]
        )
    }

    func download(_ version: String) -> FoundApp { .download(AppVersion(version)!) }

    @Test func aFirstInstallGoesToApplications() {
        #expect(plan() == .put(in: shared))
    }

    @Test func aFirstInstallGoesToTheOwnFolderWhenApplicationsCannotBeWritten() {
        #expect(plan(sharedCanChange: false) == .put(in: own))
    }

    @Test func nothingIsInstalledWhenNeitherFolderCanBeWritten() {
        #expect(plan(sharedCanChange: false, ownCanChange: false) == .stop(.couldNotInstall))
    }

    @Test(arguments: [12, 15, 25])
    func anOlderMacOSStopsBeforeAnythingElse(version: Int) {
        #expect(plan(macOS: version) == .stop(.macTooOld("\(version).5")))
        #expect(plan(macOS: version, carried: .damaged, shared: download("0.1.0")) == .stop(.macTooOld("\(version).5")))
    }

    @Test(arguments: [26, 27])
    func aSupportedMacOSInstalls(version: Int) {
        #expect(plan(macOS: version) == .put(in: shared))
    }

    @Test func aDamagedDownloadStopsEvenWithAnOlderCopyInstalled() {
        #expect(plan(carried: .damaged) == .stop(.damagedDownload))
        #expect(plan(carried: .damaged, shared: download("0.1.0")) == .stop(.damagedDownload))
    }

    @Test func anOlderCopyIsReplacedWhereItIs() {
        #expect(plan(shared: download("0.2.0")) == .put(in: shared))
        #expect(plan(own: download("0.2.0")) == .put(in: own))
    }

    @Test(arguments: ["0.2.1", "0.2.10", "1.0"])
    func theSameOrANewerCopyIsOpened(version: String) {
        #expect(plan(shared: download(version)) == .openExisting(in: shared))
        #expect(plan(own: download(version)) == .openExisting(in: own))
    }

    @Test func anOlderCopyThatCannotBeChangedIsOpened() {
        #expect(plan(shared: download("0.2.0"), sharedCanChange: false) == .openExisting(in: shared))
    }

    @Test func aCopyFromTestFlightIsOpened() {
        #expect(plan(shared: .signedByAnotherStore) == .openExisting(in: shared))
    }

    @Test func aBrokenCopyIsReplacedOrReported() {
        #expect(plan(shared: .broken) == .put(in: shared))
        #expect(plan(shared: .broken, sharedCanChange: false) == .stop(.couldNotInstall))
    }

    @Test func anUnrelatedAppWithTheSameNameIsLeftAlone() {
        #expect(plan(shared: .unrelated) == .put(in: own))
        #expect(plan(shared: .unrelated, own: .unrelated) == .stop(.nameTaken))
        #expect(plan(shared: .unrelated, ownCanChange: false) == .stop(.couldNotInstall))
    }

    @Test func versionsCompareByNumber() throws {
        #expect(try #require(AppVersion("0.2.9")) < #require(AppVersion("0.2.10")))
        #expect(try #require(AppVersion("0.9.9")) < #require(AppVersion("1.0")))
        #expect(AppVersion("1.0") == AppVersion("1.0.0"))
        #expect(AppVersion("1.0-beta") == nil)
        #expect(AppVersion("") == nil)
    }
}
