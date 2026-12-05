import DatalineCore
import SwiftUI

struct QualityView: View {
    let diagnosis: Diagnosis
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("QUALITY")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                if let grade = diagnosis.quality?.grade {
                    HStack {
                        Image(systemName: grade == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(grade == .good ? .green : grade == .fair ? .yellow : .red)
                        Text(grade.summary).font(.headline)
                        InfoButton(Explain.grade)
                    }
                    .padding(.vertical, 10)
                    Divider()
                }
                let internet = diagnosis.quality?.internet
                let router = diagnosis.quality?.router
                let pending = model.isMeasuringQuality
                MetricRow(label: "Internet delay", value: internet.map { Diagnosis.ms($0.medianMs) }, pending: pending, explain: Explain.internetDelay)
                MetricRow(label: "Jitter", value: internet.map { Diagnosis.ms($0.jitterMs) }, pending: pending, explain: Explain.jitter)
                MetricRow(label: "Packet loss", value: internet.map { Diagnosis.percent($0.lossPercent) }, pending: pending, explain: Explain.loss)
                if diagnosis.facts.hasRouter, router != nil || (pending && diagnosis.facts.gatewayAddress != nil) {
                    MetricRow(label: "Router delay", value: router.map { Diagnosis.ms($0.medianMs) }, pending: pending, explain: Explain.routerDelay(diagnosis.facts.gatewayAddress))
                }
                if case .wifi(_, let signal?) = diagnosis.facts.link {
                    MetricRow(label: "Wi‑Fi signal", value: "\(signal) dBm", explain: Explain.signal)
                }
                Divider()
                speedRow
            }
            .padding(.horizontal, 14)
            .background(Color.card, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder
    var speedRow: some View {
        HStack {
            Text("Speed")
            InfoButton(Explain.speed)
            Spacer()
            switch model.speed {
            case .idle:
                Button("Run speed test") { Task { await model.runSpeedTest() } }
                    .buttonStyle(.borderless)
            case .running:
                ProgressView().controlSize(.small)
                Text("Testing…").foregroundStyle(.secondary)
            case .done(let result):
                Text("↓ \(Int(result.downloadMbps.rounded())) · ↑ \(Int(result.uploadMbps.rounded())) Mbps")
                    .monospacedDigit()
            case .failed:
                Button("Failed, try again") { Task { await model.runSpeedTest() } }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 10)
    }
}

struct MetricRow: View {
    let label: String
    let value: String?
    var pending = false
    let explain: String

    var body: some View {
        HStack {
            Text(label)
            InfoButton(explain)
            Spacer()
            if value == nil && pending {
                ProgressView().controlSize(.small)
            } else {
                Text(value ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(value == nil ? .secondary : .primary)
            }
        }
        .padding(.vertical, 8)
    }
}

struct InfoButton: View {
    let text: String
    @State private var shown = false

    #if os(iOS)
    static let hitSize: CGFloat = 28
    #else
    static let hitSize: CGFloat = 0
    #endif

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(minWidth: InfoButton.hitSize, minHeight: InfoButton.hitSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("What is this?")
        .help(text)
        .popover(isPresented: $shown) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }
}

enum Explain {
    static let grade = "Good for video calls means internet delay of 150 ms or less, jitter of 30 ms or less, and loss of 1% or less. Over 300 ms, 50 ms or 3% calls struggle."
    static let internetDelay = "Time for a ping to reach Cloudflare's 1.1.1.1 and come back. The middle value of 10 pings."
    static let jitter = "How much the internet delay changes from one ping to the next, averaged over 10 pings. High jitter makes calls choppy."
    static let loss = "Share of the 10 pings to 1.1.1.1 that never came back."
    static let signal = "Wi‑Fi signal strength reported by macOS. -30 is excellent, -67 is fine for calls, below -75 is weak."
    static let provider = "The company your traffic reaches the internet through, as Cloudflare sees it (speed.cloudflare.com). With a VPN or iCloud Private Relay on, this is the VPN's or relay's provider."
    static let speed = "Downloads 25 MB from and uploads 10 MB to Cloudflare's speed test servers (speed.cloudflare.com). Uses mobile data if you're on it."

    static func networkName(_ platform: Platform) -> String {
        let system = platform == .iOS ? "iOS" : "macOS"
        return "\(system) only tells apps the Wi‑Fi network's name after you allow Location access. dataline reads the name and never your location."
    }

    static func routerDelay(_ address: String?) -> String {
        "Time for a ping to reach your router\(address.map { " (\($0))" } ?? "") and come back. The middle value of 10 pings. High here means a Wi‑Fi problem, not your provider."
    }
}
