import DatalineCore
import DatalineKit
import Foundation
import Observation

public enum SpeedPhase: Equatable {
    case idle
    case running
    case done(SpeedResult)
    case failed
}

@Observable
public final class AppModel {
    public private(set) var diagnosis: Diagnosis?
    public private(set) var isChecking = false
    public private(set) var speed: SpeedPhase = .idle
    public let platform: Platform
    public let location = LocationAccess()
    private let sample: Sample?
    private var recheckQueued = false

    public init(platform: Platform, arguments: [String]) {
        self.platform = platform
        let demo = arguments.firstIndex(of: "-demo").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        sample = demo.flatMap(Sample.init(rawValue:))
        location.whenChanged { [weak self] in
            Task { await self?.check() }
        }
    }

    public var verdict: Verdict? { diagnosis?.verdict }

    public func check() async {
        if let sample {
            diagnosis = sample.diagnosis
            return
        }
        guard !isChecking else {
            recheckQueued = true
            return
        }
        isChecking = true
        repeat {
            recheckQueued = false
            await diagnose()
        } while recheckQueued
        isChecking = false
    }

    public var isMeasuringQuality: Bool { isChecking && diagnosis?.quality == nil }

    private func diagnose() async {
        let facts = await Diagnoser.facts()
        let checkedAt = Date()
        let working = Verdict(facts: facts, quality: nil).isWorking
        let showingQuality = diagnosis?.verdict.isWorking == true && diagnosis?.quality != nil
        if !(working && showingQuality) {
            diagnosis = Diagnosis(facts: facts, quality: nil, checkedAt: checkedAt)
        }
        guard working else { return }
        async let provider = Diagnoser.provider()
        let quality = await Diagnoser.measureQuality(gateway: facts.gatewayAddress)
        diagnosis = Diagnosis(facts: facts, quality: quality, provider: await provider, checkedAt: checkedAt)
    }

    public func checkIfOlder(than seconds: TimeInterval) async {
        guard !isChecking else { return }
        guard let checkedAt = diagnosis?.checkedAt, Date().timeIntervalSince(checkedAt) < seconds else {
            await check()
            return
        }
    }

    public func watchNetwork() async {
        await check()
        for await _ in PathChanges.stream() {
            if speed != .running { speed = .idle }
            try? await Task.sleep(for: .seconds(1))
            await check()
        }
    }

    public func runSpeedTest() async {
        speed = .running
        do {
            speed = .done(try await SpeedTest.run())
        } catch {
            speed = .failed
        }
    }
}
