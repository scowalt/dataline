import Darwin
import Foundation

enum Ping {
    private static let echoRequest: UInt8 = 8
    private static let echoReply: UInt8 = 0

    static func once(_ address: String, sequence: UInt16, timeout: Double = 1) async -> Double? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: blockingOnce(address, sequence: sequence, timeout: timeout))
            }
        }
    }

    static func series(_ address: String, count: Int) async -> [Double?] {
        var samples: [Double?] = []
        let start = ContinuousClock.now
        for sequence in 0..<count {
            try? await Task.sleep(until: start + .milliseconds(100 * sequence), tolerance: .zero)
            samples.append(await once(address, sequence: UInt16(sequence)))
        }
        return samples
    }

    private static func blockingOnce(_ address: String, sequence: UInt16, timeout: Double) -> Double? {
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, address, &target.sin_addr) == 1 else { return nil }
        let socketHandle = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard socketHandle >= 0 else { return nil }
        defer { close(socketHandle) }
        var wait = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        setsockopt(socketHandle, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        var packet = [UInt8](repeating: 0, count: 16)
        packet[0] = echoRequest
        let identifier = UInt16.random(in: 0...UInt16.max)
        packet[4] = UInt8(identifier >> 8)
        packet[5] = UInt8(identifier & 0xff)
        packet[6] = UInt8(sequence >> 8)
        packet[7] = UInt8(sequence & 0xff)
        let sum = checksum(packet)
        packet[2] = UInt8(sum >> 8)
        packet[3] = UInt8(sum & 0xff)

        let connected = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socketHandle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        let start = DispatchTime.now()
        let deadline = start.uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        guard send(socketHandle, packet, packet.count, 0) == packet.count else { return nil }

        var reply = [UInt8](repeating: 0, count: 1024)
        while DispatchTime.now().uptimeNanoseconds < deadline {
            let received = recv(socketHandle, &reply, reply.count, 0)
            guard received > 0 else { return nil }
            let headerLength = reply[0] >> 4 == 4 ? Int(reply[0] & 0x0f) * 4 : 0
            guard received >= headerLength + 8 else { continue }
            let replySequence = UInt16(reply[headerLength + 6]) << 8 | UInt16(reply[headerLength + 7])
            if reply[headerLength] == echoReply && replySequence == sequence {
                return Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
            }
        }
        return nil
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let high = UInt32(bytes[index]) << 8
            let low = index + 1 < bytes.count ? UInt32(bytes[index + 1]) : 0
            sum += high | low
        }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(sum)
    }
}
