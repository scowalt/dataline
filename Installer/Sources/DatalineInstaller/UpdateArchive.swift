import AppleArchive
import Foundation
import System

public enum UpdateArchive {
    public static func unpack(_ archive: URL, into destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try ArchiveByteStream.withFileStream(path: FilePath(archive.path), mode: .readOnly, options: [], permissions: []) { file in
            try ArchiveStream.withDecodeStream(readingFrom: file, threadCount: 1) { stream in
                var remaining = UInt64(UpdateRelease.maximumBytes)
                var entries = 0
                while let header = try stream.readHeader() {
                    entries += 1
                    guard entries <= 256, case .string(_, let path) = header.field(forKey: .init("PAT")) else {
                        throw Problem.damagedDownload
                    }
                    if path.isEmpty && header.entryType == .directory { continue }
                    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                    guard parts.first == "Contents", path.utf8.count < 1024, !path.utf8.contains(0),
                          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Problem.damagedDownload }
                    let url = destination.appendingPathComponent(path)
                    switch header.entryType {
                    case .directory:
                        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                    case .regularFile:
                        guard case .blob(let key, let size, _) = header.field(forKey: .init("DAT")), size <= remaining,
                              case .uint(_, let mode) = header.field(forKey: .init("MOD")) else { throw Problem.damagedDownload }
                        remaining -= size
                        var data = Data(count: Int(size))
                        try data.withUnsafeMutableBytes { try stream.readBlob(key: key, into: $0) }
                        try data.write(to: url, options: .withoutOverwriting)
                        try FileManager.default.setAttributes([.posixPermissions: mode & 0o111 == 0 ? 0o644 : 0o755], ofItemAtPath: url.path)
                    default:
                        throw Problem.damagedDownload
                    }
                }
                guard remaining < UpdateRelease.maximumBytes else { throw Problem.damagedDownload }
            }
        }
    }
}
