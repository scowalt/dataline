import Darwin

enum Gateway {
    private static let ctlNet: Int32 = 4
    private static let pfRoute: Int32 = 17
    private static let netRouteFlags: Int32 = 2
    private static let routeHasGateway: Int32 = 0x2
    private static let routeMessageHeaderSize = 92
    private static let flagsOffset = 8
    private static let addressesOffset = 12
    private static let interfaceScoped: Int32 = 0x1000000
    private static let destinationBit: Int32 = 0x1
    private static let gatewayBit: Int32 = 0x2

    static func defaultIPv4() -> String? {
        var mib = [ctlNet, pfRoute, 0, AF_INET, netRouteFlags, routeHasGateway]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }
        return parse(Array(buffer.prefix(length)))
    }

    static func parse(_ bytes: [UInt8]) -> String? {
        var offset = 0
        var scopedFallback: String?
        while offset + routeMessageHeaderSize <= bytes.count {
            let messageLength = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
            guard messageLength > 0 else { return nil }
            let flags = int32(bytes, at: offset + flagsOffset)
            let addresses = int32(bytes, at: offset + addressesOffset)
            var cursor = offset + routeMessageHeaderSize
            var destination: [UInt8]?
            var gateway: [UInt8]?
            for bit in 0..<8 where addresses & (1 << bit) != 0 && cursor < offset + messageLength {
                let addressLength = Int(bytes[cursor])
                let family = addressLength > 1 ? Int32(bytes[cursor + 1]) : AF_UNSPEC
                let ipv4 = family == AF_INET && addressLength >= 8 ? Array(bytes[(cursor + 4)..<(cursor + 8)]) : nil
                if Int32(1 << bit) == destinationBit { destination = addressLength == 0 ? [0, 0, 0, 0] : ipv4 }
                if Int32(1 << bit) == gatewayBit { gateway = ipv4 }
                cursor += addressLength > 0 ? (addressLength + 3) & ~3 : 4
            }
            if destination == [0, 0, 0, 0], let gateway {
                let address = gateway.map(String.init).joined(separator: ".")
                if flags & interfaceScoped == 0 { return address }
                scopedFallback = scopedFallback ?? address
            }
            offset += messageLength
        }
        return scopedFallback
    }

    private static func int32(_ bytes: [UInt8], at offset: Int) -> Int32 {
        bytes[offset..<(offset + 4)].enumerated().reduce(Int32(0)) { $0 | Int32($1.element) << (8 * Int32($1.offset)) }
    }
}
