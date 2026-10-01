import AppKit
import SwiftUI

/// Floating ⌘K palette anchored near the top of the main window.
final class QuickOpenPanelController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private weak var parentWindow: NSWindow?
    private var panel: KeyablePanel?

    init(appState: AppState, parentWindow: NSWindow?) {
        self.appState = appState
        self.parentWindow = parentWindow
    }

    var isPresented: Bool {
        panel != nil
    }

    func present() {
        guard panel == nil else { return }
        let hosting = NSHostingController(
            rootView: QuickOpenView(
                library: appState.library,
                onSelect: { [weak self] id in
                    self?.dismiss()
                    self?.appState.revealAndSelect(id)
                },
                onCreate: { [weak self] title in
                    self?.dismiss()
                    self?.appState.newSecret(title: title)
                },
                onDismiss: { [weak self] in
                    self?.dismiss()
                }
            )
        )
        hosting.sizingOptions = .preferredContentSize
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.dismiss() }
        panel.layoutIfNeeded()
        position(panel)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func dismiss() {
        guard let panel else { return }
        self.panel = nil
        panel.orderOut(nil)
        parentWindow?.makeKeyAndOrderFront(nil)
    }

    private func position(_ panel: NSWindow) {
        guard let frame = parentWindow?.frame else { return }
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panel.frame.width / 2,
            y: frame.maxY - frame.height / 6 - panel.frame.height
        ))
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        dismiss()
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        position(panel)
    }
}
