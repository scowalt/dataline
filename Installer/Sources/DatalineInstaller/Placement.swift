import Foundation

public struct Placement {
    private static let stagePrefix = ".Install dataline "

    private let folder: URL
    private let files = FileManager.default

    public init(folder: URL) {
        self.folder = folder
    }

    public var app: URL { folder.appendingPathComponent(AppOnDisk.fileName) }

    public var canChange: Bool {
        if files.fileExists(atPath: app.path) {
            return files.isWritableFile(atPath: folder.path) && files.isWritableFile(atPath: app.path)
        }
        let existing = files.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        return files.isWritableFile(atPath: existing.path)
    }

    public func put(
        _ source: URL,
        isIntact: (URL) -> Bool,
        beforeSwap: () async throws -> Void
    ) async throws {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        removeStages()
        defer { removeStages() }
        let stage = folder.appendingPathComponent(Self.stagePrefix + UUID().uuidString)
        let staged = stage.appendingPathComponent(AppOnDisk.fileName)
        do {
            try files.createDirectory(at: stage, withIntermediateDirectories: false)
            try files.copyItem(at: source, to: staged)
            try removeQuarantine(from: staged)
        } catch where error.isOutOfSpace {
            throw Problem.noSpace
        }
        guard isIntact(staged) else { throw Problem.damagedDownload }
        try await beforeSwap()
        let target = AppOnDisk(url: app)
        guard target.isMissing || target.isDataline else { throw Problem.couldNotInstall }
        guard isIntact(staged) else { throw Problem.damagedDownload }
        let how = target.isMissing ? RENAME_EXCL : RENAME_SWAP
        guard renamex_np(staged.path, app.path, UInt32(how)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private func removeStages() {
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(Self.stagePrefix) {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func removeQuarantine(from app: URL) throws {
        let inside = files.enumerator(atPath: app.path)?.compactMap { $0 as? String } ?? []
        for path in [app.path] + inside.map({ app.appendingPathComponent($0).path }) {
            guard removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0, errno != ENOATTR else { continue }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
}

extension Error {
    var isOutOfSpace: Bool {
        let error = self as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain, [ENOSPC, EDQUOT].contains(Int32(error.code)) { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.isOutOfSpace ?? false
    }
}
