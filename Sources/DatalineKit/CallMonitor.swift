#if os(macOS)
import CoreWLAN
import DatalineCore
import Foundation
import Network

public actor CallMonitor {
    public typealias Sink = @Sendable (CallRecord) async -> Void

    private struct Headline: Equatable {
        var culprit: Culprit
        var closed: Bool
    }

    private static let beatInterval = Duration.seconds(1)
    private static let traceInterval = Duration.seconds(15)
    private static let relearnInterval = Duration.seconds(30)
    private static let saveInterval = Duration.seconds(15)
    private let app: String
    private let interfaces = NWPathMonitor()
    private var watch: CallWatch?
    private var notes = CallNotes(timeZone: TimeZone.current.identifier)
    private var endLimit = Date.distantFuture
    private var save: Sink = { _ in }
    private var changed: Sink = { _ in }
    private var learnedAt = ContinuousClock.now
    private var tracedAt: ContinuousClock.Instant?
    private var tracing: Task<Void, Never>?
    private var reachedInternet = false
    private var saved: (headlines: [Headline], at: ContinuousClock.Instant)?
    #if DEBUG
    private var fault: Fault?

    public func simulate(_ fault: Fault) {
        self.fault = fault
    }
    #endif

    public init(app: String) {
        self.app = app
    }

    public func end(by date: Date) {
        endLimit = date
    }

    public func run(save: @escaping Sink, changed: @escaping Sink = { _ in }) async -> CallRecord {
        self.save = save
        self.changed = changed
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching a call")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        interfaces.start(queue: DispatchQueue(label: "dataline.call.interfaces"))
        defer { interfaces.cancel() }

        let start = Date()
        watch = CallWatch(app: app, start: start, path: await learnPath())
        learnedAt = .now
        let lookup = Task {
            if let found = await Probes.lookUpProvider() { identify(found.provider, publicAddress: found.publicAddress) }
        }

        var next = ContinuousClock.now
        while !Task.isCancelled {
            await relearnIfNeeded()
            await beat()
            traceIfNeeded()
            await saveIfDue()
            next = max(next + Self.beatInterval, .now)
            try? await Task.sleep(until: next, clock: .continuous)
        }

        await tracing?.value
        lookup.cancel()
        await lookup.value
        watch!.end(at: min(Date(), endLimit))
        await store()
        return record!
    }

    private var record: CallRecord? {
        watch.map { notes.annotate($0.record) }
    }

    private func identify(_ provider: Provider, publicAddress: String?) {
        var provider = provider
        provider.logo = nil
        watch?.provider = provider
        notes.publicAddress = publicAddress
    }

    private func beat() async {
        let path = watch!.path
        let time = Date()
        let link = linkReading()
        let route = Interfaces.route()
        let throughVPN = route == .vpn

        async let router = Self.echo(path.router)
        async let homeBox = Self.echo(throughVPN ? nil : path.homeBox)
        async let ispEdge = Self.expiry(path, throughVPN: throughVPN)
        async let internet = Diagnoser.all(path.internet) { await Self.echo($0) }

        var beat = await Beat(time: time, link: link, route: route, router: router, homeBox: homeBox, ispEdge: ispEdge, internet: internet)
        #if DEBUG
        if let fault { beat = fault.apply(to: beat, callStart: watch!.start) }
        #endif
        reachedInternet = beat.internet.contains { $0.milliseconds != nil }
        watch!.add(beat)
        notes.add(beat)
    }

    private func relearnIfNeeded() async {
        guard let gateway = Gateway.defaultIPv4(), let path = watch?.path else { return }
        let incomplete = path.ispEdge == nil && reachedInternet && Interfaces.route() != .vpn
            && ContinuousClock.now - learnedAt >= Self.relearnInterval
        guard gateway != path.router || incomplete else { return }
        if gateway != path.router { notes.changeNetwork() }
        let learned = await learnPath()
        learnedAt = .now
        watch?.use(learned)
    }

    private func traceIfNeeded() {
        guard let watch, watch.hasOpenIncident else {
            tracedAt = nil
            return
        }
        if let tracedAt, ContinuousClock.now - tracedAt < Self.traceInterval { return }
        tracedAt = .now
        let target = watch.path.internet[0]
        tracing = Task {
            record(await HopTrace.run(toward: target))
        }
    }

    private func record(_ trace: Trace) {
        var trace = trace
        #if DEBUG
        if let fault, let watch { trace = fault.apply(to: trace, path: watch.path, callStart: watch.start) }
        #endif
        watch?.add(trace)
    }

    private var headlines: [Headline] {
        watch?.incidents.map { Headline(culprit: $0.culprit, closed: $0.end != nil) } ?? []
    }

    private func saveIfDue() async {
        let isNews = saved?.headlines != headlines
        if isNews || saved.map({ ContinuousClock.now - $0.at >= Self.saveInterval }) ?? true { await store() }
        if isNews || watch?.hasOpenIncident == true, let record { await changed(record) }
    }

    private func store() async {
        guard let record else { return }
        saved = (headlines, .now)
        await save(record)
    }

    private func linkReading() -> LinkReading {
        let physical = interfaces.currentPath.availableInterfaces.first { [.wifi, .wiredEthernet].contains($0.type) }
        if physical?.type == .wiredEthernet { return .wired }
        guard let wifi = CWWiFiClient.shared().interface() else { return .disconnected }
        guard wifi.powerOn() else { return .off }
        guard wifi.rssiValue() != 0 else { return .disconnected }
        return .wifi(WiFiReading(
            signalDBm: wifi.rssiValue(),
            noiseDBm: wifi.noiseMeasurement(),
            linkRateMbps: wifi.transmitRate(),
            channel: wifi.wlanChannel()?.channelNumber
        ))
    }

    private func learnPath() async -> PathMap {
        let router = Gateway.defaultIPv4()
        let internet = Probes.internetAddresses
        var path = PathMap(router: router, homeBox: nil, ispEdge: nil, internet: internet)
        if Interfaces.route() != .vpn {
            async let trace = HopTrace.run(toward: internet[0])
            async let modem = HopTrace.probe(PathMap.cableModemAddress)
            path = await PathMap(gateway: router, hops: trace.hops, modemAnswered: modem?.expired == false, internet: internet)
        }
        path.isPhoneHotspot = PathMap.isPhoneHotspot(gateway: router, isExpensive: interfaces.currentPath.isExpensive)
        return path
    }

    private static func echo(_ address: String?) async -> Reply {
        guard let address else { return .notProbed }
        let answer = await HopTrace.probe(address)
        return Reply(milliseconds: answer?.expired == false ? answer?.milliseconds : nil)
    }

    private static func expiry(_ path: PathMap, throughVPN: Bool) async -> Reply {
        guard !throughVPN, let edge = path.ispEdge else { return .notProbed }
        let answer = await HopTrace.probe(path.internet[0], ttl: edge.ttl)
        let pastHome = answer.map { !$0.expired || ($0.address != path.router && $0.address != path.homeBox) } ?? false
        return Reply(milliseconds: pastHome ? answer?.milliseconds : nil)
    }
}
#endif
