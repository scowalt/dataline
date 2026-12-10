import DatalineCore
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct ChainView: View {
    let hops: [Hop]
    let verdict: Verdict
    let platform: Platform
    let provider: Provider?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(hops.enumerated()), id: \.element) { index, hop in
                if index > 0 {
                    connector(to: verdict.state(of: hop))
                        .frame(height: 3)
                        .padding(.top, 21)
                }
                node(hop)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    func node(_ hop: Hop) -> some View {
        let state = verdict.state(of: hop)
        return VStack(spacing: 6) {
            icon(hop)
                .foregroundStyle(state == .unchecked ? Color.secondary : Color.primary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(state == .broken ? brokenColor.opacity(0.15) : Color.card))
                .overlay(Circle().strokeBorder(color(state), lineWidth: 2))
                .opacity(state == .unchecked ? 0.5 : 1)
            Text(label(hop))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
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
    func connector(to state: HopState) -> some View {
        switch state {
        case .ok:
            Capsule().fill(Color.green)
        case .broken:
            Line().stroke(brokenColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 5]))
        case .unchecked:
            Capsule().fill(Color.secondary.opacity(0.3))
        }
    }

    var brokenColor: Color {
        if case .signInNeeded = verdict { return .orange }
        return .red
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

    var accessibilitySummary: String {
        guard let broken = verdict.brokenHop else {
            return provider.map { "Every step to the internet works, through \($0.label)." } ?? "Every step to the internet works."
        }
        return "Connection stops at \(broken.label)."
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
