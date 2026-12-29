import DatalineCore
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct ChainView: View {
    let hops: [Hop]
    let platform: Platform
    let provider: Provider?
    let route: Route
    let brokenColor: Color
    let summary: String
    let state: (Hop) -> HopState

    init(hops: [Hop], verdict: Verdict, platform: Platform, provider: Provider?, route: Route) {
        self.hops = hops
        self.platform = platform
        self.provider = provider
        self.route = route
        brokenColor = verdict.brokenHop == .signIn ? .orange : .red
        if case .vpnMayBlockSignIn = verdict {
            summary = "Traffic goes through a VPN. Wi‑Fi sign‑in may be blocked."
        } else if let broken = verdict.brokenHop {
            summary = "Connection stops at \(broken.label)."
        } else {
            let vpn = route == .vpn ? " Traffic goes through a VPN." : ""
            summary = (provider.map { "Every step to the internet works, through \($0.label)." } ?? "Every step to the internet works.") + vpn
        }
        state = verdict.state(of:)
    }

    init(links: [ChainLink], brokenColor: Color) {
        hops = links.map(\.hop)
        platform = .macOS
        provider = nil
        route = .direct
        self.brokenColor = brokenColor
        summary = links.first { $0.state == .broken }.map { "Connection stops at \($0.hop.label)." } ?? ""
        let states = Dictionary(uniqueKeysWithValues: links.map { ($0.hop, $0.state) })
        state = { states[$0] ?? .unchecked }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(hops.enumerated()), id: \.element) { index, hop in
                if index > 0 {
                    connector(to: state(hop), tunneled: hop == .internet && route == .vpn)
                }
                node(hop)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    func node(_ hop: Hop) -> some View {
        let state = state(hop)
        return VStack(spacing: 6) {
            icon(hop)
                .foregroundStyle(state == .unchecked ? Color.secondary : Color.primary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(state == .broken ? brokenColor.opacity(0.15) : Color.card))
                .overlay(Circle().strokeBorder(color(state), lineWidth: 2))
                .opacity(state == .unchecked ? 0.5 : 1)
            VStack(spacing: 1) {
                Text(label(hop))
                    .lineLimit(2)
                if hop == .internet, route == .vpn, let city = provider?.city {
                    Text(city).lineLimit(1)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: hop == .internet && provider != nil ? 84 : 60)
    }

    func label(_ hop: Hop) -> String {
        switch hop {
        case .device: platform == .iOS ? "iPhone" : "Mac"
        case .internet: provider?.label ?? hop.label
        default: hop.label
        }
    }

    @ViewBuilder
    func icon(_ hop: Hop) -> some View {
        if hop == .internet, let logo = provider?.logo.flatMap(Self.image) {
            logo.resizable().interpolation(.high).scaledToFit()
                .frame(width: 26, height: 26)
                .clipShape(.rect(cornerRadius: 6))
        } else {
            Image(systemName: symbol(hop)).font(.system(size: 18, weight: .medium))
        }
    }

    static func image(_ data: Data) -> Image? {
        #if os(iOS)
        UIImage(data: data).map(Image.init(uiImage:))
        #else
        NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }

    @ViewBuilder
    func connector(to state: HopState, tunneled: Bool) -> some View {
        switch state {
        case .ok where tunneled:
            Capsule().fill(Color.blue.opacity(0.15))
                .overlay(Capsule().strokeBorder(Color.blue, lineWidth: 2))
                .overlay {
                    HStack(spacing: 3) {
                        Image(systemName: "lock.fill")
                        Text("VPN")
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.blue))
                }
                .frame(minWidth: 56)
                .frame(height: 16)
                .padding(.top, 14)
        case .ok:
            Capsule().fill(Color.green).frame(height: 3).padding(.top, 21)
        case .broken:
            Line().stroke(brokenColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 5]))
                .frame(height: 3).padding(.top, 21)
        case .unchecked:
            Capsule().fill(Color.secondary.opacity(0.3)).frame(height: 3).padding(.top, 21)
        }
    }

    func color(_ state: HopState) -> Color {
        switch state {
        case .ok: .green
        case .broken: brokenColor
        case .unchecked: .secondary.opacity(0.4)
        }
    }

    func symbol(_ hop: Hop) -> String {
        switch hop {
        case .device: platform == .iOS ? "iphone" : "laptopcomputer"
        case .router: "wifi.router"
        case .signIn: "key"
        case .internet: "globe"
        }
    }
}

nonisolated struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + 2, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.midY))
        }
    }
}
