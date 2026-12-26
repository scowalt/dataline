#if DEBUG
import DatalineInstaller
import Foundation

enum DebugArguments {
    static var problemToShow: Problem? {
        guard let name = values(after: "-show").first else { return nil }
        let problems: [String: Problem] = [
            "macTooOld": .macTooOld("15.5"),
            "damagedDownload": .damagedDownload,
            "noSpace": .noSpace,
            "nameTaken": .nameTaken,
            "couldNotInstall": .couldNotInstall,
            "couldNotOpen": .couldNotOpen,
        ]
        guard let problem = problems[name] else { fatalError("-show takes \(problems.keys.sorted()), not \(name)") }
        return problem
    }

    static var applicationFolders: [URL]? {
        let paths = values(after: "-applications")
        return paths.isEmpty ? nil : paths.map { URL(fileURLWithPath: $0) }
    }

    private static func values(after flag: String) -> [String] {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag) else { return [] }
        return Array(arguments[(index + 1)...].prefix { !$0.hasPrefix("-") })
    }
}
#endif
