import DatalineCore
import Darwin

enum Interfaces {
    static let unusedInternetAddress = "192.0.2.1"

    static func route() -> Route {
        Route(addresses: addresses(), internetSource: source(reaching: unusedInternetAddress))
    }

    static func addresses() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        return sequence(first: first) { $0.pointee.ifa_next }.compactMap { entry in
            guard Int32(bitPattern: entry.pointee.ifa_flags) & IFF_UP != 0,
                  let address = entry.pointee.ifa_addr,
                  let text = numericHost(address)
            else { return nil }
            return InterfaceAddress(interface: String(cString: entry.pointee.ifa_name), address: text)
        }
    }

    static func source(reaching address: String) -> String? {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = in_port_t(443).bigEndian
        guard inet_pton(AF_INET, address, &destination.sin_addr) == 1 else { return nil }
        let connected = withUnsafePointer(to: &destination) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        var local = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        return withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length) == 0 ? numericHost($0) : nil
            }
        }
    }

    static func numericHost(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        let family = Int32(address.pointee.sa_family)
        guard family == AF_INET || family == AF_INET6 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
