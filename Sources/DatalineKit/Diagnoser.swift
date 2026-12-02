import DatalineCore
import Foundation
import Network

public enum Diagnoser {
    static let pingCount = 10

    public static func run() async -> Diagnosis {
        let path = await Probes.currentPath()
        let link = await Probes.link(of: path)
        let gateway = Gateway.defaultIPv4()

        async let routerReply = routerReply(gateway)
        async let captive = all(CaptiveEndpoint.allCases, Probes.captive)
        async let names = tally(Probes.lookupNames, Probes.resolves)
        async let byAddress = tally(Probes.internetAddresses, Probes.connects)
        async let websites = tally(Probes.websites, Probes.loads)

        let facts = await Facts(
            link: link,
            gatewayAddress: gateway,
            router: routerReply,
            captive: captive,
            names: names,
            internetByAddress: byAddress,
            websites: websites
        )

        let quality = Verdict(facts: facts, quality: nil).isWorking ? await measureQuality(gateway: gateway) : nil
        return Diagnosis(facts: facts, quality: quality, checkedAt: Date())
    }

    static func routerReply(_ gateway: String?) async -> RouterReply {
        guard let gateway else { return .noGateway }
        for attempt in 0..<3 {
            if let ms = await Ping.once(gateway, sequence: UInt16(attempt)) { return .answered(milliseconds: ms) }
        }
        return .silent
    }

    static func measureQuality(gateway: String?) async -> Quality {
        async let router = gatewaySeries(gateway)
        async let internet = Ping.series(Probes.internetAddresses[0], count: pingCount)
        return await Quality(router: LatencyStats(samples: router), internet: LatencyStats(samples: internet))
    }

    static func gatewaySeries(_ gateway: String?) async -> [Double?] {
        guard let gateway else { return [] }
        return await Ping.series(gateway, count: pingCount)
    }

    static func all<Input: Sendable, Output: Sendable>(_ inputs: [Input], _ probe: @escaping @Sendable (Input) async -> Output) async -> [Output] {
        await withTaskGroup(of: (Int, Output).self) { group in
            for (index, input) in inputs.enumerated() {
                group.addTask { (index, await probe(input)) }
            }
            var results: [(Int, Output)] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    static func tally<Input: Sendable>(_ inputs: [Input], _ probe: @escaping @Sendable (Input) async -> Bool) async -> Tally {
        let results = await all(inputs, probe)
        return Tally(succeeded: results.filter(\.self).count, attempted: results.count)
    }
}

public enum SpeedTest {
    static let downloadBytes = 25_000_000
    static let uploadBytes = 10_000_000

    public static func run() async throws -> SpeedResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)

        let downloadURL = URL(string: "https://speed.cloudflare.com/__down?bytes=\(downloadBytes)")!
        let downloadStart = Date()
        let (body, _) = try await session.data(from: downloadURL)
        let downloadSeconds = Date().timeIntervalSince(downloadStart)

        var upload = URLRequest(url: URL(string: "https://speed.cloudflare.com/__up")!)
        upload.httpMethod = "POST"
        let uploadStart = Date()
        _ = try await session.upload(for: upload, from: Data(count: uploadBytes))
        let uploadSeconds = Date().timeIntervalSince(uploadStart)

        return SpeedResult(
            downloadMbps: SpeedResult.mbps(bytes: body.count, seconds: downloadSeconds),
            uploadMbps: SpeedResult.mbps(bytes: uploadBytes, seconds: uploadSeconds)
        )
    }
}
