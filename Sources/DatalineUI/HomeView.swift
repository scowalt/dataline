import DatalineCore
import SwiftUI

#if os(iOS)
import SafariServices
import UIKit
#else
import AppKit
#endif

public struct HomeView: View {
    let model: AppModel
    @State private var signInPage: SignInPage?
    @State private var copiedAt: Date?

    #if os(macOS)
    private var calls: CallSharing?

    public init(model: AppModel, calls: CallSharing) {
        self.model = model
        self.calls = calls
    }
    #endif

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        #if os(iOS)
        ScrollView { content() }
            .background(Color.groupedBackground)
            .refreshable { await model.check() }
            .sheet(item: $signInPage, onDismiss: { Task { await model.check() } }) { page in
                SafariView(url: page.url).ignoresSafeArea()
            }
        #else
        Group {
            if let calls, let consent = calls.consent {
                ConsentView(calls: calls, consent: consent)
            } else {
                FittedToScreen {
                    if let calls, calls.state != .notLinked {
                        CallsView(calls: calls, perform: perform) { content(collapsesDetails: true) }
                    } else {
                        content()
                    }
                } footer: {
                    EmptyView()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    @ViewBuilder
    func content(collapsesDetails: Bool = false) -> some View {
        if let diagnosis = model.diagnosis {
            DiagnosisView(
                diagnosis: diagnosis,
                model: model,
                collapsesDetails: collapsesDetails,
                copied: copiedAt != nil,
                perform: perform,
                copyReport: copyReport
            )
            .padding()
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Checking your connection…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 300)
        }
    }

    func perform(_ action: FixAction) {
        switch action {
        case .openSignIn(let portal):
            openSignIn(portal ?? SignInPage.fallback)
        case .openWiFiSettings:
            #if os(macOS)
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
            #endif
        case .copyFlushDNSCommand:
            copy(Advice.flushDNSCommand)
        case .checkAgain:
            Task { await model.check() }
        }
    }

    func openSignIn(_ url: URL) {
        #if os(iOS)
        signInPage = SignInPage(url: url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        copiedAt = Date()
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedAt = nil
        }
    }

    func copyReport() {
        guard let diagnosis = model.diagnosis else { return }
        copy(diagnosis.report(platform: model.platform))
    }
}

struct SignInPage: Identifiable {
    static let fallback = URL(string: "http://neverssl.com")!
    var id: URL { url }
    var url: URL
}

#if os(iOS)
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

extension Color {
    static var groupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var card: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }
}
