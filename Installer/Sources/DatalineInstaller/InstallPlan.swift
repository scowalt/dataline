import Foundation

public struct AppVersion: Sendable, Comparable {
    private let parts: [Int]

    public init?(_ text: String) {
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else { return nil }
        parts = numbers.compactMap { $0 }
    }

    private func part(_ index: Int) -> Int {
        parts.indices.contains(index) ? parts[index] : 0
    }

    public static func == (left: AppVersion, right: AppVersion) -> Bool {
        !(left < right) && !(right < left)
    }

    public static func < (left: AppVersion, right: AppVersion) -> Bool {
        let count = max(left.parts.count, right.parts.count)
        for index in 0..<count where left.part(index) != right.part(index) {
            return left.part(index) < right.part(index)
        }
        return false
    }
}

public enum CarriedApp: Sendable, Equatable {
    case intact(AppVersion)
    case damaged
}

public enum FoundApp: Sendable, Equatable {
    case nothing
    case download(AppVersion)
    case signedByAnotherStore
    case broken
    case unrelated
}

public struct Folder: Sendable, Equatable {
    public var url: URL
    public var canChange: Bool
    public var found: FoundApp

    public init(url: URL, canChange: Bool, found: FoundApp) {
        self.url = url
        self.canChange = canChange
        self.found = found
    }
}

public enum Problem: Error, Sendable, Equatable {
    case macTooOld(String)
    case damagedDownload
    case noSpace
    case nameTaken
    case couldNotInstall
    case couldNotOpen
}

public enum InstallPlan: Sendable, Equatable {
    case put(in: URL)
    case openExisting(in: URL)
    case stop(Problem)

    public static let oldestMacOS = 26

    public init(macOS: OperatingSystemVersion, carried: CarriedApp, folders: [Folder]) {
        guard macOS.majorVersion >= Self.oldestMacOS else {
            self = .stop(.macTooOld("\(macOS.majorVersion).\(macOS.minorVersion)"))
            return
        }
        guard case .intact(let version) = carried else {
            self = .stop(.damagedDownload)
            return
        }
        for folder in folders {
            switch folder.found {
            case .nothing, .unrelated:
                continue
            case .download(let installed) where installed < version && folder.canChange:
                self = .put(in: folder.url)
            case .download, .signedByAnotherStore:
                self = .openExisting(in: folder.url)
            case .broken:
                self = folder.canChange ? .put(in: folder.url) : .stop(.couldNotInstall)
            }
            return
        }
        if let free = folders.first(where: { $0.found == .nothing && $0.canChange }) {
            self = .put(in: free.url)
        } else {
            self = .stop(folders.allSatisfy { $0.found == .unrelated } ? .nameTaken : .couldNotInstall)
        }
    }
}
