import DatalineCore
import Foundation
import Testing

@Suite struct SituationTests {
    private static let runs = setting("SITUATION_RUNS") ?? 200
    private static let firstRun = setting("SITUATION_FIRST_RUN") ?? 0

    private static func setting(_ name: String) -> Int? {
        ProcessInfo.processInfo.environment[name].flatMap(Int.init)
    }

    @Test(arguments: Situation.all)
    func neverNamesAPartThatWasNotAtFault(_ situation: Situation) async {
        let outcomes = await withTaskGroup { group in
            for run in 0..<Self.runs { group.addTask { (run, situation.outcome(run: Self.firstRun + run)) } }
            return await group.reduce(into: [(Int, Outcome)]()) { $0.append($1) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let tallied = Tallied(situation: situation, outcomes: outcomes)
        print(tallied.row)

        #expect(outcomes.indices.filter { outcomes[$0].isWrong } == [])
        #expect(outcomes.indices.filter { outcomes[$0].wasWrongOnTheWay } == [])
        #expect(outcomes.indices.filter { outcomes[$0].misstatesWhatWorked } == [])
        #expect(outcomes.indices.filter { outcomes[$0].misstatesTheHotspot } == [])
        #expect(outcomes.indices.filter { outcomes[$0].followsHerHome } == [])
        let whileSwitching: Set<String> = ["wifiOrRouter", "undetermined(notEnoughEvidence)", "undetermined(phoneHotspot)"]
        #expect(outcomes.indices.filter { !outcomes[$0].shownWhileSwitching.isSubset(of: whileSwitching) } == [])
        switch situation.answer {
        case .named(let labels, let least):
            #expect(tallied.share { labels.contains($0.main?.label ?? "") } >= least)
        case .nothing(let least):
            #expect(tallied.share(\.found.isEmpty) >= least)
        }
    }

    @Test func theSameSeedGivesTheSameCall() {
        let situation = Situation.all[0]
        #expect(situation.outcome(run: 7).main?.seconds == situation.outcome(run: 7).main?.seconds)
    }
}
