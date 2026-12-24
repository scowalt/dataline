import Foundation
import Testing
@testable import DatalineCore

private let callStart = Date(timeIntervalSince1970: 1_796_220_000)

private func at(_ second: Int) -> Date { callStart.addingTimeInterval(Double(second)) }

private let strong = LinkReading.wifi(WiFiReading(signalDBm: -55))
private let weak = LinkReading.wifi(WiFiReading(signalDBm: -82))

private let plainPath = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: .init(address: "10.0.0.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"])
private let modemPath = PathMap(router: "192.168.1.1", homeBox: "192.168.100.1", ispEdge: .init(address: "10.0.0.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"])

private struct Line {
    var link = strong
    var route = Route.direct
    var router: Double? = 4
    var homeBox: Double? = 6
    var ispEdge: Double? = 12
    var internet: [Double?] = [18, 20]

    static let healthy = Line()

    func silent(from leg: Leg) -> Line {
        var line = self
        let index = Leg.allCases.firstIndex(of: leg)!
        if index <= 0 { line.router = nil }
        if index <= 1 { line.homeBox = nil }
        if index <= 2 { line.ispEdge = nil }
        line.internet = [nil, nil]
        return line
    }

    func slow(from leg: Leg, ms: Double = 420) -> Line {
        var line = self
        let index = Leg.allCases.firstIndex(of: leg)!
        if index <= 0 { line.router = ms }
        if index <= 1 { line.homeBox = ms }
        if index <= 2 { line.ispEdge = ms }
        line.internet = [ms, ms]
        return line
    }

    func with(_ change: (inout Line) -> Void) -> Line {
        var line = self
        change(&line)
        return line
    }

    func beat(_ second: Int, path: PathMap) -> Beat {
        Beat(
            time: at(second),
            link: link,
            route: route,
            router: path.router == nil ? .notProbed : Reply(milliseconds: router),
            homeBox: path.homeBox == nil || route == .vpn ? .notProbed : Reply(milliseconds: homeBox),
            ispEdge: path.ispEdge == nil || route == .vpn ? .notProbed : Reply(milliseconds: ispEdge),
            internet: internet.map(Reply.init(milliseconds:))
        )
    }
}

private struct Script {
    var watch: CallWatch
    var second = 0

    init(_ path: PathMap = plainPath) {
        watch = CallWatch(app: "us.zoom.xos", start: callStart, path: path)
    }

    mutating func play(_ line: Line, _ beats: Int) {
        for _ in 0..<beats {
            watch.add(line.beat(second, path: watch.path))
            second += 1
        }
    }

    mutating func finish() -> [Incident] {
        watch.end(at: at(second))
        return watch.incidents
    }
}

private func incidents(_ bad: Line, path: PathMap = plainPath, healthy: Line = .healthy, seconds: Int = 20) -> [Incident] {
    var script = Script(path)
    script.play(healthy, 30)
    script.play(bad, seconds)
    script.play(healthy, 30)
    return script.finish()
}

private func expectOutage(_ found: [Incident], _ culprit: Culprit, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(found.count == 1, sourceLocation: sourceLocation)
    #expect(found.first?.kind == .outage, sourceLocation: sourceLocation)
    #expect(found.first?.culprit == culprit, sourceLocation: sourceLocation)
    #expect(found.first?.start == at(30), sourceLocation: sourceLocation)
    #expect(found.first?.end == at(50), sourceLocation: sourceLocation)
}

@Suite struct CallWatchOutageTests {
    @Test func healthyCallHasNoIncidentsAndKeepsStats() {
        var script = Script()
        script.play(.healthy, 120)
        #expect(script.finish().isEmpty)
        let record = script.watch.record
        #expect(record.end == at(120))
        #expect(record.path.answeredWhileHealthy == [.router, .ispEdge, .internet])
        #expect(record.stats.map(\.leg) == [.router, .ispEdge, .internet, .internet])
        #expect(record.stats.allSatisfy { $0.probed == 120 && $0.answered == 120 })
        #expect(record.stats.last?.address == "8.8.8.8")
        #expect(record.stats.last?.latency?.medianMs == 20)
    }

    private let gone = Line.healthy.silent(from: .router).with { $0.link = .disconnected }

    @Test func linkThatVanishesAfterAStrongSignalIsWiFiOrTheRouter() {
        expectOutage(incidents(gone), .wifiOrRouter)
    }

    @Test func linkThatVanishesWhenTheSignalWasAlwaysWeakIsWiFiOrTheRouter() {
        expectOutage(incidents(gone, healthy: Line.healthy.with { $0.link = weak }), .wifiOrRouter)
    }

    @Test func linkThatVanishesAfterTheSignalFadesIsWiFi() {
        var fading = Script()
        fading.play(.healthy, 27)
        fading.play(Line.healthy.with { $0.link = weak }, 3)
        fading.play(gone, 20)
        fading.play(.healthy, 30)
        expectOutage(fading.finish(), .wifi)
    }

    @Test func callThatStartsDisconnectedDoesNotGuess() {
        var script = Script()
        script.play(gone, 10)
        #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
    }

    @Test func turningWiFiOffAndOnDuringAnOutageKeepsTheCulprit() {
        let edgeDown = Line.healthy.silent(from: .ispEdge)
        for silentFirst in [5, 10] {
            var script = Script()
            script.play(.healthy, 30)
            script.play(edgeDown, silentFirst)
            script.play(gone, 40)
            #expect(script.watch.incidents.map(\.culprit) == [.modemOrLine(homeBoxAnswered: nil)])
            script.play(Line.healthy.silent(from: .router), 40)
            script.play(edgeDown, 40)
            script.play(.healthy, 30)
            #expect(script.finish().map(\.culprit) == [.modemOrLine(homeBoxAnswered: nil)])
        }
    }

    @Test func joiningAHotspotDuringAnOutageKeepsTheCulprit() {
        let hotspot = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"])
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .ispEdge), 10)
        script.play(gone, 5)
        script.watch.use(hotspot)
        script.play(.healthy, 30)
        let found = script.finish()
        #expect(found.map(\.culprit) == [.modemOrLine(homeBoxAnswered: nil)])
        #expect(found.map(\.end) == [at(45)])
    }

    @Test func routerThatGoesSilentBeforeTheLinkDisappearsIsTheRouter() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .router), 6)
        script.play(gone, 100)
        script.play(.healthy, 30)
        #expect(script.finish().map(\.culprit) == [.router])
    }

    @Test func disconnectWithinTheFirstSilentBeatsStillComesFirst() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .ispEdge), 2)
        script.play(gone, 20)
        script.play(.healthy, 30)
        #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
    }

    @Test func onlyACallThatNeverGotThroughSaysSo() {
        var never = Script()
        never.play(Line.healthy.silent(from: .internet), 20)
        #expect(never.finish().map(\.culprit) == [.undetermined(.noHealthyBaseline)])

        var once = Script()
        once.play(.healthy, 1)
        once.play(Line.healthy.silent(from: .internet), 4)
        #expect(once.watch.incidents.map(\.culprit) == [.undetermined(.notEnoughEvidence)])

        var lateStart = Script()
        lateStart.play(Line.healthy.silent(from: .internet), 20)
        lateStart.play(.healthy, 30)
        lateStart.play(Line.healthy.silent(from: .internet), 4)
        #expect(lateStart.finish().map(\.culprit) == [.undetermined(.noHealthyBaseline), .undetermined(.notEnoughEvidence)])

        var dropsAgainAtOnce = Script()
        dropsAgainAtOnce.play(Line.healthy.silent(from: .internet), 20)
        dropsAgainAtOnce.play(.healthy, 5)
        dropsAgainAtOnce.play(Line.healthy.silent(from: .internet), 4)
        #expect(dropsAgainAtOnce.finish().map(\.culprit) == [.undetermined(.noHealthyBaseline), .undetermined(.notEnoughEvidence)])
    }

    @Test func aDropAfterMovingToAnotherNetworkIsNotACallThatNeverGotThrough() {
        let hotspot = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"])
        var script = Script()
        script.play(.healthy, 30)
        script.watch.use(hotspot)
        script.play(Line.healthy.silent(from: .internet), 4)
        #expect(script.finish().map(\.culprit) == [.undetermined(.notEnoughEvidence)])
    }

    @Test func disconnectBeforeTheOutageCouldBeJudgedDoesNotGuessUntilTheNetworkStaysGone() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .ispEdge), 3)
        script.play(gone, 30)
        #expect(script.watch.incidents.map(\.culprit) == [.undetermined(.notEnoughEvidence)])
        script.play(gone, 1)
        #expect(script.watch.incidents.map(\.culprit) == [.router])
    }

    @Test func outageIsNamedAfterFiveSeconds() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .internet), 4)
        #expect(script.watch.incidents.map(\.culprit) == [.undetermined(.notEnoughEvidence)])
        script.play(Line.healthy.silent(from: .internet), 1)
        #expect(script.watch.incidents.map(\.culprit) == [.isp])
    }

    @Test func silentRouterWhileJoinedIsNeverBlamedAlone() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .router), 300)
        #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
    }

    @Test func networkThatVanishesForThirtySecondsIsTheRouter() {
        for joinedFirst in [0, 1, 6, 20] {
            var script = Script()
            script.play(.healthy, 30)
            script.play(Line.healthy.silent(from: .router), joinedFirst)
            script.play(gone, 30)
            #expect(script.watch.incidents.map(\.culprit) == [.wifiOrRouter])
            script.play(gone, 1)
            #expect(script.watch.incidents.map(\.culprit) == [.router])
        }
    }

    @Test func turningWiFiOffIsNotProofThatTheRouterIsGone() {
        let off = gone.with { $0.link = .off }
        for (before, seconds) in [(0, 90), (10, 5), (10, 90)] {
            var script = Script()
            script.play(.healthy, 30)
            script.play(gone, before)
            script.play(off, seconds)
            script.play(gone, 60)
            #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
        }
    }

    @Test func rejoiningEndsTheProofThatTheRouterIsGone() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(gone, 20)
        script.play(Line.healthy.silent(from: .router), 2)
        script.play(gone, 60)
        #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
    }

    @Test func movingToAnotherNetworkEndsTheProofThatTheRouterIsGone() {
        let hotspot = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"])
        var script = Script()
        script.play(.healthy, 30)
        script.play(gone, 20)
        script.watch.use(hotspot)
        script.play(gone, 60)
        #expect(script.finish().map(\.culprit) == [.wifiOrRouter])
    }

    @Test func modemThatAnswersAgainBeforeItsLineIsNotCleared() {
        var script = Script(modemPath)
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .homeBox), 40)
        script.play(Line.healthy.silent(from: .ispEdge), 60)
        script.play(.healthy, 30)
        #expect(script.finish().map(\.culprit) == [.modemOrLine(homeBoxAnswered: false)])
    }

    @Test func modemThatGoesQuietLaterIsNotCleared() {
        var script = Script(modemPath)
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .ispEdge), 10)
        #expect(script.watch.incidents.map(\.culprit) == [.modemOrLine(homeBoxAnswered: true)])
        script.play(Line.healthy.silent(from: .homeBox), 3)
        script.play(Line.healthy.silent(from: .ispEdge), 30)
        #expect(script.finish().map(\.culprit) == [.modemOrLine(homeBoxAnswered: false)])
    }

    @Test func cableDrop() {
        let wired = Line.healthy.with { $0.link = .wired }
        let dropped = wired.silent(from: .router).with { $0.link = .disconnected }
        expectOutage(incidents(dropped, healthy: wired), .router)
    }

    @Test func weakWiFi() {
        expectOutage(incidents(Line.healthy.silent(from: .router).with { $0.link = weak }), .wifi)
    }

    @Test func routerSilentOnStrongWiFi() {
        expectOutage(incidents(Line.healthy.silent(from: .router)), .wifiOrRouter)
    }

    @Test func homeBoxSilent() {
        expectOutage(incidents(Line.healthy.silent(from: .homeBox), path: modemPath), .modemOrLine(homeBoxAnswered: false))
    }

    @Test func homeBoxAnsweringWithTheISPEdgeSilent() {
        expectOutage(incidents(Line.healthy.silent(from: .ispEdge), path: modemPath), .modemOrLine(homeBoxAnswered: true))
    }

    @Test func noHomeBoxKnown() {
        expectOutage(incidents(Line.healthy.silent(from: .ispEdge)), .modemOrLine(homeBoxAnswered: nil))
    }

    @Test func ispFailurePastTheEdge() {
        expectOutage(incidents(Line.healthy.silent(from: .internet)), .isp)
        expectOutage(incidents(Line.healthy.silent(from: .internet), path: modemPath), .isp)
    }

    @Test func nearLegThatIgnoresPingsWhileFartherOnesAnswerIsNotBroken() {
        #expect(incidents(Line.healthy.with { $0.router = nil }).isEmpty)
        let ignoring = Line.healthy.silent(from: .internet).with { $0.router = nil }
        expectOutage(incidents(ignoring), .isp)
    }

    @Test func legThatNeverAnsweredWhenHealthyIsNotEvidence() {
        let quietRouter = Line.healthy.with { $0.router = nil }
        expectOutage(incidents(quietRouter.silent(from: .router), healthy: quietRouter), .undetermined(.routerNeverAnswered))

        let quietEdge = Line.healthy.with { $0.ispEdge = nil }
        expectOutage(incidents(quietEdge.silent(from: .internet), healthy: quietEdge), .undetermined(.ispEdgeUnknown))

        let quietModem = Line.healthy.with { $0.homeBox = nil }
        expectOutage(incidents(quietModem.silent(from: .ispEdge), path: modemPath, healthy: quietModem), .modemOrLine(homeBoxAnswered: nil))
    }

    @Test func callThatStartsDuringAnOutageDoesNotGuess() {
        var script = Script()
        script.play(Line.healthy.silent(from: .ispEdge), 20)
        #expect(script.finish().map(\.culprit) == [.undetermined(.noHealthyBaseline)])
    }

    @Test func oneBadInternetTargetOutOfTwoIsNotAnIncident() {
        #expect(incidents(Line.healthy.with { $0.internet = [nil, 20] }, seconds: 120).isEmpty)
        #expect(incidents(Line.healthy.with { $0.internet = [18, 900] }, seconds: 120).isEmpty)
    }

    @Test func twoSilentBeatsAreNotAnOutage() {
        var script = Script()
        script.play(.healthy, 10)
        script.play(Line.healthy.silent(from: .router), 2)
        script.play(.healthy, 10)
        #expect(script.finish().isEmpty)
    }

    @Test func oneFlapIsOneIncident() {
        let down = Line.healthy.silent(from: .internet)
        var script = Script()
        script.play(.healthy, 30)
        script.play(down, 6)
        script.play(.healthy, 3)
        script.play(down, 11)
        script.play(.healthy, 30)
        expectOutage(script.finish(), .isp)
    }

    @Test func separateOutagesAreSeparateIncidents() {
        let down = Line.healthy.silent(from: .internet)
        var script = Script()
        script.play(.healthy, 10)
        script.play(down, 5)
        script.play(.healthy, 20)
        script.play(down, 5)
        script.play(.healthy, 20)
        #expect(script.finish().map(\.start) == [at(10), at(35)])
    }

    @Test func incidentKeepsThirtySecondsBeforeItAndTheTracesTakenDuringIt() {
        let trace = Trace(time: at(62), target: "1.1.1.1", hops: [TraceHop(ttl: 1, address: "192.168.1.1", milliseconds: 3)])
        var script = Script()
        script.watch.add(trace)
        script.play(.healthy, 60)
        script.play(Line.healthy.silent(from: .internet), 5)
        script.watch.add(trace)
        script.play(.healthy, 30)
        let found = script.finish()
        #expect(found.first?.beats.first?.time == at(30))
        #expect(found.first?.beats.last?.time == at(69))
        #expect(found.first?.traces == [trace])
    }

    @Test func sleepGapIsNotAnOutage() {
        let down = Line.healthy.silent(from: .router)
        var script = Script()
        script.play(.healthy, 10)
        script.play(down, 2)
        script.second += 600
        script.play(down, 2)
        script.play(.healthy, 10)
        #expect(script.finish().isEmpty)
    }

    @Test func rejoiningWiFiAfterSleepIsNotAnOutage() {
        var script = Script()
        script.play(.healthy, 30)
        script.second += 600
        script.play(gone, 12)
        script.play(.healthy, 60)
        #expect(script.finish().isEmpty)
    }

    @Test func outageStillThereThirtySecondsAfterWakingStartsAtTheWake() {
        var script = Script()
        script.play(.healthy, 60)
        script.second += 600
        script.play(gone, 5)
        script.play(Line.healthy.silent(from: .internet), 24)
        #expect(script.watch.incidents.isEmpty)
        script.play(Line.healthy.silent(from: .internet), 10)
        let found = script.finish()
        #expect(found.map(\.start) == [at(660)])
        #expect(found.map(\.culprit) == [.isp])
    }

    @Test func sleepEndsAnOpenIncidentAtTheLastBeat() {
        var script = Script()
        script.play(.healthy, 10)
        script.play(Line.healthy.silent(from: .router), 5)
        script.second += 600
        script.play(.healthy, 10)
        let found = script.finish()
        #expect(found.count == 1)
        #expect(found.first?.end == at(14))
    }

    @Test func throughAVPNTheProviderCannotBeJudged() {
        let vpn = Line.healthy.with { $0.route = .vpn }
        expectOutage(incidents(vpn.silent(from: .internet), healthy: vpn), .undetermined(.vpn))
        expectOutage(incidents(vpn.silent(from: .internet), path: modemPath), .undetermined(.vpn))
        expectOutage(incidents(vpn.silent(from: .router), healthy: vpn), .wifiOrRouter)
    }

    @Test func callThatEndsMidIncident() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .internet), 10)
        #expect(script.watch.incidents.first?.end == nil)
        #expect(script.watch.hasOpenIncident)
        let found = script.finish()
        #expect(found.map(\.end) == [at(40)])
        #expect(!script.watch.hasOpenIncident)
        script.play(.healthy, 5)
        #expect(script.watch.record.end == at(40))
        #expect(script.watch.record.incidents == found)
    }

    @Test func callThatEndsWhileRecoveringKeepsTheRecoveryTime() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .internet), 10)
        script.play(.healthy, 2)
        #expect(script.finish().map(\.end) == [at(40)])
    }

    @Test func joiningAnotherNetworkKeepsTheCulpritFromTheNetworkThatFailed() {
        let hotspot = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"])
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .ispEdge), 10)
        script.watch.use(hotspot)
        script.play(Line.healthy.silent(from: .router), 3)
        script.play(.healthy, 10)
        let found = script.finish()
        #expect(found.map(\.culprit) == [.modemOrLine(homeBoxAnswered: nil)])
        #expect(found.first?.path.router == "192.168.1.1")
        #expect(script.watch.path.router == "172.20.10.1")
    }

    @Test func recordSurvivesARoundTrip() throws {
        var script = Script(modemPath)
        script.play(.healthy, 30)
        script.play(Line.healthy.silent(from: .homeBox), 10)
        script.watch.provider = Provider(name: "Honest Networks, LLC", asn: 29852)
        _ = script.finish()
        let data = try CallRecord.encoder().encode(script.watch.record)
        let decoded = try CallRecord.decoder().decode(CallRecord.self, from: data)
        #expect(decoded == script.watch.record)
        #expect(decoded.schemaVersion == 1)
    }
}

@Suite struct CallWatchDegradedTests {
    private func degraded(_ bad: Line, path: PathMap = plainPath, healthy: Line = .healthy) -> [Incident] {
        incidents(bad, path: path, healthy: healthy, seconds: 90)
    }

    private func expectDegraded(_ found: [Incident], _ culprit: Culprit, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(found.map(\.kind) == [.degraded], sourceLocation: sourceLocation)
        #expect(found.first?.culprit == culprit, sourceLocation: sourceLocation)
        #expect(found.first?.start == at(30), sourceLocation: sourceLocation)
    }

    @Test func atTheRouter() {
        expectDegraded(degraded(Line.healthy.slow(from: .router)), .wifiOrRouter)
        expectDegraded(degraded(Line.healthy.slow(from: .router).with { $0.link = weak }), .wifi)
    }

    @Test func atTheHomeBox() {
        expectDegraded(degraded(Line.healthy.slow(from: .homeBox), path: modemPath), .modemOrLine(homeBoxAnswered: false))
    }

    @Test func atTheISPEdge() {
        expectDegraded(degraded(Line.healthy.slow(from: .ispEdge), path: modemPath), .modemOrLine(homeBoxAnswered: true))
        expectDegraded(degraded(Line.healthy.slow(from: .ispEdge)), .modemOrLine(homeBoxAnswered: nil))
    }

    @Test func atTheInternet() {
        expectDegraded(degraded(Line.healthy.slow(from: .internet)), .isp)
    }

    @Test func slowNearLegWithFastFartherOnesIsNotAnIncident() {
        #expect(degraded(Line.healthy.with { $0.router = 900 }).isEmpty)
    }

    @Test func endsAtTheLastSlowBeat() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.slow(from: .internet), 90)
        script.play(.healthy, 90)
        #expect(script.finish().map(\.end) == [at(119)])
    }

    @Test func lastingRiseToAGoodDelayIsNotDegraded() {
        var script = Script()
        script.play(.healthy, 900)
        let slower = Line.healthy.slow(from: .internet, ms: 75)
        script.play(slower, 500)
        for _ in 0..<2 {
            script.play(Line.healthy.silent(from: .router), 1)
            script.play(slower, 29)
        }
        script.play(slower, 1200)
        #expect(script.finish().isEmpty)
    }

    @Test func slownessEndsWhenTheDelayIsNoLongerPoor() {
        var script = Script()
        script.play(.healthy, 120)
        script.play(Line.healthy.slow(from: .internet), 100)
        script.play(Line.healthy.slow(from: .internet, ms: 250), 600)
        #expect(!script.watch.hasOpenIncident)
        #expect(script.finish().map(\.end) == [at(219)])
    }

    @Test func blameFollowsALastingChange() {
        var script = Script()
        script.play(.healthy, 120)
        script.play(Line.healthy.slow(from: .ispEdge, ms: 200), 900)
        script.play(Line.healthy.slow(from: .ispEdge, ms: 200).with { $0.internet = [420, 420] }, 90)
        #expect(script.finish().map(\.culprit) == [.isp])
    }

    @Test func oneLostBeatInAMinuteIsNotDegraded() {
        var script = Script()
        script.play(.healthy, 40)
        script.play(Line.healthy.silent(from: .router), 1)
        script.play(.healthy, 40)
        #expect(script.finish().isEmpty)
    }

    @Test func repeatedDropsAreDegraded() {
        var script = Script()
        script.play(.healthy, 40)
        for _ in 0..<7 {
            script.play(Line.healthy.silent(from: .internet), 1)
            script.play(.healthy, 7)
        }
        script.play(.healthy, 90)
        let found = script.finish()
        #expect(found.map(\.kind) == [.degraded])
        #expect(found.map(\.culprit) == [.isp])
        #expect(found.first?.start == at(40))
        #expect(found.first?.end == at(88))
    }

    @Test func fourLostBeatsInAMinuteAreNotDegraded() {
        var script = Script()
        script.play(.healthy, 40)
        for _ in 0..<4 {
            script.play(Line.healthy.silent(from: .router), 1)
            script.play(.healthy, 9)
        }
        script.play(.healthy, 60)
        #expect(script.finish().isEmpty)
    }

    private func blips(_ script: inout Script, signal: LinkReading = strong) {
        for _ in 0..<5 {
            script.play(Line.healthy.with { $0.link = signal }, 9)
            script.play(Line.healthy.silent(from: .router).with { $0.link = .disconnected }, 1)
        }
    }

    @Test func repeatedShortDisconnectsAreWiFiOrTheRouter() {
        for (signal, culprit) in [(strong, Culprit.wifiOrRouter), (weak, .wifi)] {
            var script = Script()
            script.play(.healthy, 40)
            blips(&script, signal: signal)
            script.play(.healthy, 90)
            let found = script.finish()
            #expect(found.map(\.kind) == [.degraded])
            #expect(found.map(\.culprit) == [culprit])
        }
    }

    @Test func shortDisconnectDuringSlownessDoesNotChangeTheCulprit() {
        let slow = Line.healthy.slow(from: .internet)
        let drop = Line.healthy.silent(from: .router).with { $0.link = .disconnected }
        var after = Script()
        after.play(.healthy, 30)
        after.play(slow, 60)
        after.play(drop, 2)
        after.play(slow, 30)
        after.play(.healthy, 90)
        #expect(after.finish().map(\.culprit) == [.isp])

        var before = Script()
        before.play(.healthy, 40)
        before.play(drop, 2)
        before.play(slow, 90)
        before.play(.healthy, 90)
        #expect(before.finish().map(\.culprit) == [.isp])
    }

    @Test func disconnectAfterEarlierTroubleDoesNotChangeTheCulprit() {
        var script = Script()
        script.play(.healthy, 40)
        for _ in 0..<7 {
            script.play(Line.healthy.silent(from: .internet), 1)
            script.play(.healthy, 4)
        }
        script.play(Line.healthy.silent(from: .router).with { $0.link = .disconnected }, 2)
        script.play(.healthy, 90)
        let found = script.finish()
        #expect(found.map(\.kind) == [.degraded])
        #expect(found.map(\.culprit) == [.isp])
    }

    @Test func outageIsNotAlsoCountedAsDegraded() {
        var script = Script()
        script.play(.healthy, 90)
        script.play(Line.healthy.silent(from: .internet), 15)
        script.play(.healthy, 90)
        #expect(script.finish().map(\.kind) == [.outage])
    }

    @Test func slownessBeforeAnOutageEndsWhereTheOutageBegins() {
        var script = Script()
        script.play(.healthy, 30)
        script.play(Line.healthy.slow(from: .internet), 60)
        script.play(Line.healthy.silent(from: .internet), 10)
        script.play(.healthy, 30)
        let found = script.finish()
        #expect(found.map(\.kind) == [.degraded, .outage])
        #expect(found.map(\.start) == [at(30), at(90)])
        #expect(found.map(\.end) == [at(89), at(100)])
    }
}

@Suite struct CallPresenceTests {
    private let zoom = "us.zoom.xos"

    private func use(input: Bool = false, output: Bool = false, app: String = "us.zoom.xos") -> [AudioUse] {
        [AudioUse(bundleID: app, input: input, output: output)]
    }

    @Test func startsWhenZoomUsesTheMicrophone() {
        var presence = CallPresence()
        #expect(presence.add(use(output: true), at: at(0)) == nil)
        #expect(presence.add(use(input: true, app: "com.apple.FaceTime"), at: at(1)) == nil)
        #expect(presence.add(use(input: true), at: at(2)) == .started(app: zoom, at: at(2)))
    }

    @Test func startsWhenZoomPlaysForTwentySecondsWithoutABreak() {
        var presence = CallPresence()
        for second in stride(from: 0, to: 20, by: 2) { #expect(presence.add(use(output: true), at: at(second)) == nil) }
        #expect(presence.add(use(output: true), at: at(20)) == .started(app: zoom, at: at(20)))
        #expect(presence.add(use(), at: at(22)) == nil)
        #expect(presence.add(use(), at: at(36)) == .ended(app: zoom, at: at(20)))
    }

    @Test func soundsWithBreaksAndOtherAppsDoNotStartACall() {
        var presence = CallPresence()
        for second in stride(from: 0, to: 200, by: 2) {
            #expect(presence.add(use(output: second % 20 != 0), at: at(second)) == nil)
            #expect(presence.add(use(output: second % 20 != 0) + use(input: true, output: true, app: "com.apple.Music"), at: at(second + 1)) == nil)
        }
    }

    @Test func mutedListenerStaysInTheCallAndItEndsAfterTheGracePeriod() {
        var presence = CallPresence()
        _ = presence.add(use(input: true), at: at(0))
        #expect(presence.add(use(output: true), at: at(100)) == nil)
        #expect(presence.add(use(), at: at(110)) == nil)
        #expect(presence.add(use(), at: at(115)) == .ended(app: zoom, at: at(100)))
        #expect(presence.add(use(output: true), at: at(116)) == nil)
    }
}

@Suite struct PathMapTests {
    private func hops(_ addresses: String?...) -> [TraceHop] {
        addresses.enumerated().map { TraceHop(ttl: $0.offset + 1, address: $0.element, milliseconds: $0.element.map { _ in 3 }) }
    }

    private func map(_ hops: [TraceHop], modem: Bool = false, gateway: String? = "192.168.1.1") -> PathMap {
        PathMap(gateway: gateway, hops: hops, modemAnswered: modem, internet: ["1.1.1.1", "8.8.8.8"])
    }

    @Test func secondHopPastTheRouterIsTheISPEdge() {
        #expect(map(hops("192.168.1.1", "10.0.73.222")).ispEdge == .init(address: "10.0.73.222", ttl: 2))
        #expect(map(hops("192.168.1.1", "172.16.4.1")).ispEdge?.address == "172.16.4.1")
        #expect(map(hops("192.168.1.1", "216.230.71.65")).homeBox == nil)
    }

    @Test func secondHomeRouterAndCableModemAreHomeBoxes() {
        let double = map(hops("192.168.1.1", "192.168.0.1", "68.85.1.1"))
        #expect(double.homeBox == "192.168.0.1")
        #expect(double.ispEdge == .init(address: "68.85.1.1", ttl: 3))
        #expect(map(hops("192.168.1.1", "68.85.1.1"), modem: true).homeBox == "192.168.100.1")
        #expect(map(hops("192.168.100.1", "68.85.1.1"), modem: true, gateway: "192.168.100.1").homeBox == nil)
    }

    @Test func silentOrUnreachedHopsLeaveNoISPEdge() {
        #expect(map(hops("192.168.1.1", nil)).ispEdge == nil)
        #expect(map(hops("192.168.1.1", nil, "68.85.2.1")).ispEdge?.ttl == 3)
        #expect(map(hops("192.168.1.1", "1.1.1.1")).ispEdge == nil)
        #expect(map(hops("192.168.1.1", "68.85.1.1"), gateway: nil).ispEdge == nil)
    }
}
