import Foundation

public enum SharingState: Sendable, Equatable, Codable {
    case notLinked
    case on(sharingWith: String)
    case paused(sharingWith: String)
    case refused(sharingWith: String)

    public enum Event: Sendable, Equatable {
        case linked(sharingWith: String)
        case switchedOff
        case switchedOn
        case refusedByServer
        case removed
    }

    public func after(_ event: Event) -> SharingState {
        switch (self, event) {
        case (_, .linked(let name)): .on(sharingWith: name)
        case (_, .removed): .notLinked
        case (.on(let name), .switchedOff): .paused(sharingWith: name)
        case (.paused(let name), .switchedOn): .on(sharingWith: name)
        case (.on(let name), .refusedByServer): .refused(sharingWith: name)
        default: self
        }
    }

    public var sharingWith: String? {
        switch self {
        case .notLinked: nil
        case .on(let name), .paused(let name), .refused(let name): name
        }
    }

    public var isOn: Bool {
        if case .on = self { true } else { false }
    }
}

public struct JoinLink: Sendable, Equatable {
    public var code: String

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "dataline",
              url.host()?.lowercased() == "link",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let code = items.first(where: { $0.name == "code" })?.value,
              code.wholeMatch(of: /[A-Za-z0-9_-]{16,64}/) != nil
        else { return nil }
        self.code = code
    }
}
