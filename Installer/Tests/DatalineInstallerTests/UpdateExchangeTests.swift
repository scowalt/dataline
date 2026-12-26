import Foundation
import Testing
@testable import DatalineInstaller

@MainActor
struct UpdateExchangeTests {
    enum Scenario: CaseIterable { case valid, busy, damaged, refused, failed }

    @Test(arguments: Scenario.allCases)
    func keepsTheOldAppUnlessRelaunchSucceeds(_ scenario: Scenario) async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let app = folder.appendingPathComponent("installed")
        let staged = folder.appendingPathComponent("candidate")
        try Data([1]).write(to: app)
        try Data([2]).write(to: staged)
        var opened = false
        do {
            let result = try await UpdateExchange(installed: app, candidate: staged).perform(
                validate: { _, _ in if scenario == .damaged { throw Problem.damagedDownload } },
                ready: { scenario != .busy },
                relaunch: {
                    opened = true
                    #expect(try Data(contentsOf: app) == Data([2]))
                    if scenario == .failed { throw Problem.couldNotOpen }
                    return scenario != .refused
                }
            )
            #expect(result == (scenario == .valid))
        } catch let problem as Problem {
            #expect(problem == (scenario == .failed ? .couldNotOpen : .damagedDownload))
        }
        #expect(opened == [.valid, .failed, .refused].contains(scenario))
        #expect(try Data(contentsOf: app) == Data([scenario == .valid ? 2 : 1]))
    }
}
