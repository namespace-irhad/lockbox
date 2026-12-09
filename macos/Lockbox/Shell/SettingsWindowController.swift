import AppKit
import SwiftUI

enum SettingsTab: Int {
    case general
    case security
}

@MainActor
final class SettingsWindowController {
    private let appState: AppState
    private let showMainWindow: () -> Void
    private var window: NSWindow?

    init(appState: AppState, showMainWindow: @escaping () -> Void) {
        self.appState = appState
        self.showMainWindow = showMainWindow
    }

    func show(_ tab: SettingsTab? = nil) {
        if window == nil {
            window = makeWindow()
        }
        if let tab, let tabs = window?.contentViewController as? NSTabViewController {
            tabs.selectedTabViewItemIndex = tab.rawValue
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(tab(
            String(localized: "General"),
            symbol: "gearshape",
            root: GeneralSettingsView()
        ))
        tabs.addTabViewItem(tab(
            String(localized: "Security"),
            symbol: "lock.shield",
            root: SecuritySettingsView(
                security: appState.security,
                cliAccess: appState.cliAccess
            ) { [weak self] action in
                self?.handle(action)
            }
        ))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func tab(_ label: String, symbol: String, root: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: root)
        controller.title = label
        controller.sizingOptions = .preferredContentSize
        let item = NSTabViewItem(viewController: controller)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    private func handle(_ action: SettingsAction) {
        close()
        showMainWindow()
        switch action {
        case .changePassword:
            appState.errorMessage = nil
            appState.security.activeSheet = .changePassword
        case .regenerateRecovery:
            if !appState.security.hasRecovery || MacAlerts.confirmRegenerateRecovery() {
                appState.security.generateRecoveryCode()
            }
        }
    }
}
