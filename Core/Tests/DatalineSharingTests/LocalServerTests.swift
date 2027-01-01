import Foundation
import Testing
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

@Test func anOfflineServerKeepsItsPort() throws {
    let server = LocalServer(listening: false)
    defer { server.stop() }
    let beforeStart = try competingBindError(on: server.port)
    #expect(beforeStart == EADDRINUSE)
    server.start()
    server.stop()
    let whileStopped = try competingBindError(on: server.port)
    #expect(whileStopped == EADDRINUSE)
}

private func competingBindError(on port: UInt16) throws -> Int32 {
    #if canImport(Glibc)
    let socketType = Int32(SOCK_STREAM.rawValue)
    #else
    let socketType = SOCK_STREAM
    #endif
    let descriptor = socket(AF_INET, socketType, 0)
    try #require(descriptor >= 0)
    defer { close(descriptor) }
    var reuse: Int32 = 1
    let size = socklen_t(MemoryLayout<Int32>.size)
    try #require(setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, size) == 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 ? 0 : errno
        }
    }
}
