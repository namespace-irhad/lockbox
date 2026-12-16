import AppKit
import SwiftUI

@MainActor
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
                onCopy: { [weak self] id in
                    guard self?.appState.copyPrimary(id: id) == true else { return }
                    self?.dismiss()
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
            palette: hosting,
            styleMask: [.borderless],
            collectionBehavior: .fullScreenAuxiliary
        )
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.dismiss() }
        position(panel)
        panel.present()
        self.panel = panel
    }

    func dismiss() {
        guard let panel else { return }
        self.panel = nil
        panel.dismiss(animated: appState.security.stage == .unlocked)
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
