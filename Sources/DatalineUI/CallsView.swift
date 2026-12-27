#if os(macOS)
import DatalineCore
import DatalineSharing
import SwiftUI

struct CallsView<Home: View>: View {
    let calls: CallSharing
    let perform: (FixAction) -> Void
    @ViewBuilder let home: Home

    var body: some View {
        if let drop = calls.drop {
            DropView(steady: drop, perform: perform)
                .padding()
                .onAppear(perform: calls.dismissConfirmation)
        } else {
            VStack(spacing: 0) {
                if case .after(let summary, let status) = calls.summary {
                    SummaryView(summary: summary, status: status, sharingWith: calls.state.sharingWith ?? "", done: calls.dismissSummary)
                        .padding()
                        .onAppear(perform: calls.dismissConfirmation)
                } else if let name = calls.confirmedRecipient {
                    confirmation(sharingWith: name)
                        .padding()
                } else {
                    home
                }
                ShareBox(calls: calls)
                    .padding([.horizontal, .bottom])
            }
        }
    }

    private func confirmation(sharingWith name: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("Connected to \(name)")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                Text("You're all set")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("You can close this window. dataline keeps running in the menu bar. It checks your connection during Zoom calls and sends \(name) a report after each call.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: calls.dismissConfirmation) {
                Text("Done").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
    }
}

struct DropView: View {
    let steady: SteadyDrop
    let perform: (FixAction) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let drop = steady.drop(at: timeline.date)
            content(drop, at: timeline.date)
                .animation(.easeInOut(duration: 0.3), value: drop)
        }
    }

    private func content(_ drop: Drop, at now: Date) -> some View {
        let recovery = drop.recovery
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(recovery.title)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(recovery.detail)
                    .fixedSize(horizontal: false, vertical: true)
                Button { perform(.openWiFiSettings) } label: {
                    Text("Open Wi‑Fi settings").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text("If Zoom doesn't reconnect, rejoin the call.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ChainView(links: drop.chain, brokenColor: drop.kind == .outage ? .red : .orange)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                Text(drop.headline(at: now))
                    .font(.subheadline.weight(.semibold))
                Text(drop.explanation)
                    .contentTransition(.opacity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .card()
        }
    }
}

struct SummaryView: View {
    let summary: CallSummary
    let status: ReportStatus
    let sharingWith: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Zoom call, \((summary.start..<summary.end).formatted(.interval.hour().minute()))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(summary.headline)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            if summary.rows.count > 6 {
                ScrollView { rows }
                    .frame(height: 260)
                    .background(Color.callCard, in: .rect(cornerRadius: 14))
            } else {
                rows.background(Color.callCard, in: .rect(cornerRadius: 14))
            }

            Text("\(summary.cause) \(status.sentence(sharingWith: sharingWith))")
                .fixedSize(horizontal: false, vertical: true)
                .card()

            Button(action: done) {
                Text("Done").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(summary.rows) { row in
                if row.id != summary.rows.first?.id { Divider() }
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.start.formatted(date: .omitted, time: .shortened))
                        Text(row.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(row.duration)
                        .monospacedDigit()
                }
                .padding(.vertical, 9)
            }
        }
        .padding(.horizontal, 14)
    }
}

struct ShareBox: View {
    let calls: CallSharing
    @State private var confirmingRemoval = false

    private var name: String { calls.state.sharingWith ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if case .refused = calls.state {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("The link to \(name) stopped working", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .symbolRenderingMode(.multicolor)
                        Text("Calls aren't being watched or shared. Ask \(name) for a new link.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Toggle(isOn: Binding(get: { calls.state.isOn }, set: { calls.setSharing($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share call reports with \(name)")
                                .fixedSize(horizontal: false, vertical: true)
                            Text(calls.state.isOn
                                ? "Network measurements only. Never audio, video or who's on the call."
                                : "Off. Calls aren't being watched or shared.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                }
            }
            .card()

            if confirmingRemoval {
                HStack {
                    Text("You'll need a new link to share again.")
                    Spacer()
                    Button("Cancel") { confirmingRemoval = false }
                    Button("Remove", role: .destructive) {
                        confirmingRemoval = false
                        calls.removeLink()
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 4)
            } else {
                Button("Remove this link") { confirmingRemoval = true }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }
}

struct ConsentView: View {
    let calls: CallSharing
    let consent: CallSharing.Consent

    private var recipient: String { calls.consentRecipient ?? "the person who sent you this link" }

    private static let sent = [
        "When a Zoom call started and ended, and when your connection dropped or got slow",
        "Your Wi‑Fi signal strength, and how your router, modem and internet provider answered, with their network addresses",
        "Whether your Mac used Wi‑Fi, a network cable or a phone's hotspot, and whether a VPN was on",
        "Your internet provider's name, your time zone and dataline's version",
        "Once a day, that dataline is running",
        "If dataline can't read or save a report while sharing is on, PostHog gets the error type, macOS and dataline's build number",
    ]

    private static let neverSent = [
        "Your Wi‑Fi network's name or your public IP address",
        "Your location",
        "Anything about the meeting or who's in it",
        "Audio or video",
    ]

    var body: some View {
        FittedToScreen {
            details
                .padding([.horizontal, .top])
                .padding(.bottom, 14)
        } footer: {
            VStack(spacing: 0) {
                Divider()
                actions
                    .padding()
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(calls.consentRecipient.map { "Share call reports with \($0)?" } ?? "Share call reports?")
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("If Zoom cuts out, \(recipient) can help you figure out why.")
                    .fixedSize(horizontal: false, vertical: true)
                if let current = calls.state.sharingWith {
                    Text("This replaces your link to \(current).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            list("Sent", Self.sent, symbol: "arrow.up.circle.fill", color: .blue)
            list("Never sent", Self.neverSent, symbol: "minus.circle.fill", color: .secondary)

            Text("You can stop at any time with the switch in dataline.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Open dataline when I log in", isOn: Binding(
                    get: { consent.openAtLogin },
                    set: { calls.consent?.openAtLogin = $0 }
                ))
                .toggleStyle(.checkbox)
                Text("dataline has to be running to see a call.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }

            if case .failed(let problem) = consent.phase {
                Label(message(problem), systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
                    .card()
            }

            HStack {
                Button("Not now") { calls.declineConsent() }
                    .disabled(consent.phase == .linking)
                Spacer()
                if consent.phase == .linking { ProgressView().controlSize(.small) }
                if consent.phase != .failed(.linkDoesNotWork) {
                    Button("Share") { calls.share() }
                        .buttonStyle(.borderedProminent)
                        .disabled(consent.phase == .linking)
                }
            }
            .controlSize(.large)
        }
    }

    private func list(_ title: String, _ items: [String], symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: symbol).foregroundStyle(color)
                        Text(item).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .card()
        }
    }

    private func message(_ problem: Sharing.LinkProblem) -> String {
        switch problem {
        case .linkDoesNotWork: "This link doesn't work anymore. Ask \(recipient) for a new one."
        case .unreachable: "Couldn't reach the server. Check your internet, then choose Share again."
        case .couldNotSave: "This Mac couldn't save the link. Choose Share to try again."
        }
    }
}

private extension Color {
    static var callCard: Color { .primary.opacity(0.05) }
}

private extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.callCard, in: .rect(cornerRadius: 14))
    }
}
#endif
