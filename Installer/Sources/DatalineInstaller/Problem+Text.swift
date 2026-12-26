extension Problem {
    public var title: String {
        switch self {
        case .macTooOld: "This Mac needs macOS \(InstallPlan.oldestMacOS)"
        case .damagedDownload: "This download is damaged"
        case .noSpace: "There isn’t enough space on this Mac"
        case .nameTaken: "The name dataline is already used"
        case .couldNotInstall: "dataline couldn’t be installed"
        case .couldNotOpen: "dataline is installed, but it didn’t open"
        }
    }

    public var whatToDo: String {
        switch self {
        case .macTooOld(let version):
            "dataline doesn’t work on macOS \(version), which this Mac has now. Tell the person who sent you the link."
        case .damagedDownload:
            "Go back to the page with the Download button, download dataline again and open the new file."
        case .noSpace:
            "Empty the Trash or delete something you don’t need. Then open Install dataline again."
        case .nameTaken:
            "Both Applications folders on this Mac hold something else called dataline. Rename the one in Applications, then open Install dataline again."
        case .couldNotInstall:
            "Restart this Mac and open Install dataline again. If you see this message again, tell the person who sent you the link."
        case .couldNotOpen:
            "Restart this Mac. Then open dataline from the Applications folder."
        }
    }
}
