#if os(macOS)
import AppKit
import SwiftUI

struct FittedToScreen<Content: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @State private var room: CGFloat = 600
    @State private var contentHeight: CGFloat?
    @State private var footerHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .frame(height: contentHeight.map { min($0, max(room - footerHeight, 80)) })
            footer.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .background(ScreenFit { room = $0 })
    }
}

private struct ScreenFit: NSViewRepresentable {
    let measured: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScreenFitView {
        let view = ScreenFitView()
        view.measured = measured
        return view
    }

    func updateNSView(_ view: ScreenFitView, context: Context) {
        view.measured = measured
    }
}

private final class ScreenFitView: NSView {
    var measured: (CGFloat) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(fit), name: name, object: window)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(fit), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DispatchQueue.main.async { [weak self] in self?.fit() }
    }

    @objc private func fit() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = Self.visibleFrame(of: screen)
        let room = visible.height - (window.frame.height - window.contentLayoutRect.height)
        DispatchQueue.main.async { [measured] in measured(room) }
        var origin = window.frame.origin
        origin.x = max(visible.minX, min(origin.x, visible.maxX - window.frame.width))
        origin.y = min(max(origin.y, visible.minY), visible.maxY - window.frame.height)
        if origin != window.frame.origin { window.setFrameOrigin(origin) }
    }

    private static func visibleFrame(of screen: NSScreen) -> NSRect {
        var visible = screen.visibleFrame
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-screenHeight"), arguments.indices.contains(index + 1), let height = Double(arguments[index + 1]) {
            let cut = screen.frame.height - height
            visible.origin.y += cut
            visible.size.height -= cut
        }
        #endif
        return visible
    }
}
#endif
