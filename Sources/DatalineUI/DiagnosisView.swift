import DatalineCore
import SwiftUI

struct DiagnosisView: View {
    let diagnosis: Diagnosis
    let model: AppModel
    let collapsesDetails: Bool
    let copied: Bool
    let perform: (FixAction) -> Void
    let copyReport: () -> Void

    private var verdict: Verdict { diagnosis.verdict }
    private var advice: Advice { Advice(verdict: verdict, platform: model.platform, onMobileData: diagnosis.facts.link == .cellular, route: diagnosis.facts.route) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if !collapsesDetails { networkName }
                Text(advice.headline)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(alignment: .leading, spacing: 10) {
                ChainView(hops: verdict.hops(for: diagnosis.facts), verdict: verdict, platform: model.platform, provider: diagnosis.provider, route: diagnosis.facts.route)
                if diagnosis.facts.route == .vpnBypassed {
                    Label("VPN on, but internet traffic doesn't go through it", systemImage: "lock.open")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !advice.explanation.isEmpty {
                Text(advice.explanation)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.card, in: .rect(cornerRadius: 14))
            }

            if let primary = advice.primary, let action = primary.action {
                Button { perform(action) } label: {
                    Text(primary.title).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            if verdict.isWorking {
                if collapsesDetails {
                    callQuality
                } else {
                    quality
                }
            }

            if !advice.fixes.isEmpty {
                FixList(title: verdict.isWorking ? "To improve it" : "Still stuck? Try in order", fixes: advice.fixes, perform: perform)
            }

            if collapsesDetails {
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 16) {
                        networkName
                        if verdict.isWorking { quality }
                        footer
                    }
                    .padding(.top, 8)
                }
            } else {
                footer
            }
        }
    }

    private var networkName: some View {
        HStack(spacing: 8) {
            Text(diagnosis.facts.networkName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if case .wifi(nil, _) = diagnosis.facts.link, model.location.state == .notAsked {
                Button("Show network name") { model.location.ask() }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                InfoButton(Explain.networkName(model.platform))
            }
        }
    }

    @ViewBuilder
    private var callQuality: some View {
        if let grade = diagnosis.quality?.grade {
            CallGradeView(grade: grade)
        } else if model.isMeasuringQuality {
            ProgressView("Checking call quality…").controlSize(.small)
        } else {
            Text("Call quality unavailable").foregroundStyle(.secondary)
        }
    }

    private var quality: some View {
        QualityView(diagnosis: diagnosis, model: model, showsGrade: !collapsesDetails)
    }

    private var footer: some View {
        HStack {
            Text("Checked \(diagnosis.checkedAt.formatted(date: .omitted, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if model.isChecking { ProgressView().controlSize(.small) }
            Spacer()
            Button(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc", action: copyReport)
                .font(.footnote)
            Button("Check again", systemImage: "arrow.clockwise") { perform(.checkAgain) }
                .labelStyle(.iconOnly)
                .disabled(model.isChecking)
        }
        .buttonStyle(.borderless)
    }
}

struct FixList: View {
    let title: String
    let fixes: [Fix]
    let perform: (FixAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(fixes.enumerated()), id: \.element.id) { index, fix in
                    if index > 0 { Divider().padding(.leading, 40) }
                    row(number: index + 1, fix: fix)
                }
            }
            .background(Color.card, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder
    func row(number: Int, fix: Fix) -> some View {
        let content = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(fix.title).foregroundStyle(.primary)
                Text(fix.detail).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if fix.action != nil {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(.rect)

        if let action = fix.action {
            Button { perform(action) } label: { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}
