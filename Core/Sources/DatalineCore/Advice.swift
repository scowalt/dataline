import Foundation

public enum Platform: Sendable {
    case iOS
    case macOS
}

public enum FixAction: Sendable, Equatable {
    case openSignIn(URL?)
    case openWiFiSettings
    case copyFlushDNSCommand
    case checkAgain
}

public struct Fix: Sendable, Equatable, Identifiable {
    public var id: String { title }
    public var title: String
    public var detail: String
    public var action: FixAction?

    public init(_ title: String, _ detail: String, action: FixAction? = nil) {
        self.title = title
        self.detail = detail
        self.action = action
    }
}

public struct Advice: Sendable, Equatable {
    public var headline: String
    public var explanation: String
    public var primary: Fix?
    public var fixes: [Fix]

    public static let flushDNSCommand = "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"

    public init(verdict: Verdict, platform: Platform, onMobileData: Bool = false, route: Route = .direct) {
        let settings = platform == .iOS ? "Settings › Wi‑Fi" : "System Settings › Wi‑Fi"
        let privateAddress = Fix(
            "Turn off Private Wi‑Fi Address",
            platform == .iOS
                ? "Settings › Wi‑Fi › ⓘ next to this network › Private Wi‑Fi Address › Off."
                : "System Settings › Wi‑Fi › Details next to this network › Private Wi‑Fi address › Off."
        )
        let vpn = Fix("Turn off your VPN or iCloud Private Relay", "They hide the sign‑in page and block name lookups on many public networks.")
        let rejoin = Fix("Forget this network and join again", "\(settings), forget the network, then pick it again.")
        let vpnFirst = route == .vpn
            ? [Fix("Turn off the VPN or exit node", "Everything you send goes to where the VPN exits before it reaches the internet. That adds delay.")]
            : []
        let restartRouter = Fix("Restart the router", "If it's your router, unplug it for 10 seconds. Give it 2 minutes to come back.")

        switch verdict {
        case .offline:
            headline = "You're not connected to anything"
            explanation = "This device isn't on Wi‑Fi, Ethernet or mobile data."
            primary = platform == .macOS
                ? Fix("Open Wi‑Fi settings", "", action: .openWiFiSettings)
                : Fix("Check again", "", action: .checkAgain)
            fixes = [
                Fix("Join a Wi‑Fi network", "\(settings), then pick a network."),
                platform == .iOS
                    ? Fix("Turn off Airplane Mode", "Control Center, tap the plane.")
                    : Fix("Check the cable", "If you use Ethernet, unplug it and plug it back in."),
            ]
        case .signInNeeded(let portal) where onMobileData:
            headline = "Your carrier wants you to sign in"
            explanation = "Mobile data works, but your carrier blocks the internet until you sign in or add data."
            primary = Fix("Open sign‑in page", "", action: .openSignIn(portal))
            fixes = [vpn]
        case .signInNeeded(let portal):
            headline = "This Wi‑Fi wants you to sign in"
            explanation = "The network works, but it blocks the internet until you accept its terms or log in."
            primary = Fix("Open sign‑in page", "", action: .openSignIn(portal))
            fixes = [vpn, privateAddress, rejoin]
        case .vpnMayBlockSignIn(let portal):
            headline = "Your VPN may be blocking Wi‑Fi sign‑in"
            explanation = "If you use a Tailscale exit node, choose Exit Node → None. For another VPN, disconnect it. Sign in to Wi‑Fi, then turn your exit node or VPN back on."
            primary = Fix("Open sign‑in page", "", action: .openSignIn(portal))
            fixes = [Fix("Check again", "After changing your VPN settings, check whether the sign‑in page appears.", action: .checkAgain)]
        case .routerSilent:
            headline = "Your Wi‑Fi isn't reaching the router"
            explanation = "You're joined to the network, but nothing past it answers."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = [
                Fix("Turn Wi‑Fi off and on", "\(settings), switch it off, wait 5 seconds, switch it on."),
                rejoin,
                vpn,
                restartRouter,
            ]
        case .providerDown where onMobileData:
            headline = "Mobile data isn't reaching the internet"
            explanation = "Your phone has a mobile connection, but nothing on the internet answers."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = [
                Fix("Turn Airplane Mode on and off", "Control Center, tap the plane twice."),
                Fix("Move to where the signal is stronger", "Near a window or outside usually helps."),
                vpn,
            ]
        case .providerDown:
            headline = "Your router is fine. The internet past it isn't."
            explanation = "The router answers, but nothing on the internet does. That's usually the internet provider."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = [
                Fix("Restart the modem and router", "Unplug both for 10 seconds. Plug in the modem first."),
                Fix("Check your provider's outage page", platform == .iOS ? "Use mobile data to load it." : "Use your phone's hotspot to load it."),
                platform == .iOS
                    ? Fix("Use mobile data for now", "\(settings), turn Wi‑Fi off.")
                    : Fix("Use your phone's hotspot for now", "Pick your iPhone in the Wi‑Fi menu."),
                vpn,
            ]
        case .namesNotResolving:
            headline = "Website names aren't being looked up"
            explanation = "The internet answers, but DNS, the service that turns names like apple.com into addresses, fails for most of them."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = [vpn, Fix("Remove any DNS profile or custom DNS", platform == .iOS ? "Settings › General › VPN & Device Management." : "System Settings › Network › Wi‑Fi › Details › DNS.")]
                + (platform == .macOS ? [Fix("Flush the DNS cache", "Copies the Terminal command. It asks for your password.", action: .copyFlushDNSCommand)] : [])
                + (onMobileData ? [] : [restartRouter])
        case .websitesBlocked:
            headline = "Something is blocking websites"
            explanation = "The internet answers, but secure websites don't load. A VPN, a proxy or a half‑finished sign‑in usually causes this."
            primary = Fix("Open sign‑in page", "", action: .openSignIn(nil))
            fixes = [vpn, Fix("Try another network", "If it works there, this network filters traffic.")]
        case .slow where onMobileData:
            headline = "Working, but slow"
            explanation = "You're online, but delay or dropped packets will make calls and video stutter."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = vpnFirst + [
                Fix("Move to where the signal is stronger", "Near a window or outside usually helps."),
                Fix("Pause big downloads and backups", "Uploads like photo backup slow everything else down."),
                Fix("Switch to Wi‑Fi if you can", "Wi‑Fi is usually steadier than mobile data for calls."),
            ]
        case .slow:
            headline = "Working, but slow"
            explanation = "You're online, but delay or dropped packets will make calls and video stutter."
            primary = Fix("Check again", "", action: .checkAgain)
            fixes = vpnFirst + [
                Fix("Move closer to the router", "Walls and floors cut Wi‑Fi speed fast."),
                Fix("Pause big downloads and backups", "Uploads like photo backup slow everything else down."),
                Fix("Use the 5 GHz network if there is one", "It's faster at short range."),
            ]
        case .working:
            headline = "Your internet is working"
            explanation = ""
            primary = nil
            fixes = []
        }
    }
}
