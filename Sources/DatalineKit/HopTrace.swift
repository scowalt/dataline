#if os(macOS)
import DatalineCore
import Darwin
import Foundation

enum HopTrace {
    struct Answer: Sendable {
        var address: String
        var expired: Bool
        var milliseconds: Double
    }

    private static let echoRequest: UInt8 = 8
    private static let echoReply: UInt8 = 0
    private static let timeExceeded: UInt8 = 11
    private static let timeout = 0.9
    private static let maximumHops = 8

    static func run(toward target: String) async -> Trace {
        let time = Date()
        let answers = await Diagnoser.all(Array(1...maximumHops)) { await probe(target, ttl: $0) }
        let reached = answers.firstIndex { $0?.expired == false }
        let hops = answers.prefix(reached.map { $0 + 1 } ?? answers.count).enumerated().map { index, answer in
            TraceHop(ttl: index + 1, address: answer?.address, milliseconds: answer?.milliseconds)
        }
        return Trace(time: time, target: target, hops: hops)
    }

    static func probe(_ address: String, ttl: Int? = nil) async -> Answer? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: blockingProbe(address, ttl: ttl))
            }
        }
    }

    private static func blockingProbe(_ address: String, ttl: Int?) -> Answer? {
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, address, &target.sin_addr) == 1 else { return nil }
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        if let ttl {
            var value = Int32(ttl)
            guard setsockopt(descriptor, IPPROTO_IP, IP_TTL, &value, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return nil }
        }

        let identifier = UInt16.random(in: 0...UInt16.max)
        let sequence = UInt16.random(in: 0...UInt16.max)
        var packet = [UInt8](repeating: 0, count: 16)
        packet[0] = echoRequest
        packet.replaceSubrange(4..<8, with: [identifier, sequence].flatMap(bytes))
        packet.replaceSubrange(2..<4, with: bytes(checksum(packet)))

        let start = DispatchTime.now().uptimeNanoseconds
        let sent = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(descriptor, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { return nil }

        var buffer = [UInt8](repeating: 0, count: 1500)
        while true {
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            guard elapsed < timeout else { return nil }
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, Int32((timeout - elapsed) * 1000) + 1) > 0 else { return nil }
            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, buffer.count, 0, $0, &fromLength)
                }
            }
            guard received > 0 else { return nil }
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            guard let kind = match(Array(buffer.prefix(received)), identifier: identifier, sequence: sequence) else { continue }
            var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &from.sin_addr, &host, socklen_t(host.count)) != nil else { return nil }
            let source = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return Answer(address: source, expired: kind == timeExceeded, milliseconds: milliseconds)
        }
    }

    private static func match(_ packet: [UInt8], identifier: UInt16, sequence: UInt16) -> UInt8? {
        func headerLength(at offset: Int) -> Int {
            packet.count > offset && packet[offset] >> 4 == 4 ? Int(packet[offset] & 0x0f) * 4 : 0
        }
        func isOurs(at offset: Int) -> Bool {
            packet.count >= offset + 8 && Array(packet[(offset + 4)..<(offset + 8)]) == [identifier, sequence].flatMap(bytes)
        }
        let start = headerLength(at: 0)
        guard packet.count >= start + 8 else { return nil }
        switch packet[start] {
        case echoReply:
            return isOurs(at: start) ? echoReply : nil
        case timeExceeded:
            let quoted = start + 8
            let echo = quoted + headerLength(at: quoted)
            return echo > quoted && isOurs(at: echo) && packet[echo] == echoRequest ? timeExceeded : nil
        default:
            return nil
        }
    }

    private static func bytes(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xff)]
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum = stride(from: 0, to: bytes.count, by: 2).reduce(UInt32(0)) { sum, index in
            sum + UInt32(bytes[index]) << 8 + UInt32(index + 1 < bytes.count ? bytes[index + 1] : 0)
        }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(sum)
    }
}
#endif
