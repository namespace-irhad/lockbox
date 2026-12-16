import AppKit
import Combine

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private static let recentSecretLimit = 10

    private struct CopyTarget {
        enum Kind {
            case field(Int)
            case totp(Int)
            case all
        }

        let secretId: String
        let kind: Kind
    }

    private final class LazySecretSubmenu: NSMenu {
        let secretId: String

        init(secretId: String) {
            self.secretId = secretId
            super.init(title: "")
        }

        @available(*, unavailable)
        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    private let appState: AppState
    private let openWindow: () -> Void
    private let openSettings: () -> Void
    private let presentUnlock: () -> Void
    private var statusItem: NSStatusItem?
    private var stageObserver: AnyCancellable?
    private var defaultsObserver: DefaultsChangeObserver?

    init(
        appState: AppState,
        openWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void,
        presentUnlock: @escaping () -> Void
    ) {
        self.appState = appState
        self.openWindow = openWindow
        self.openSettings = openSettings
        self.presentUnlock = presentUnlock
        super.init()
        applyPreference()
        stageObserver = appState.security.stageChanged.sink { [weak self] stage in
            self?.showIcon(for: stage)
        }
        defaultsObserver = DefaultsChangeObserver { [weak self] in
            self?.applyPreference()
        }
    }

    private func applyPreference() {
        let enabled = DockVisibility.hidden
            || UserDefaults.standard.bool(forKey: PreferenceKey.menuBarEnabled)
        if enabled, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            showIcon(for: appState.security.stage)
        } else if !enabled, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func showIcon(for stage: VaultStage) {
        let unlocked = stage == .unlocked
        let image = NSImage.symbol(unlocked ? "lock.open.fill" : "lock.fill", pointSize: 14, weight: .medium)
        image?.isTemplate = true
        image?.accessibilityDescription = unlocked
            ? String(localized: "Lockbox, unlocked")
            : String(localized: "Lockbox, locked")
        statusItem?.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let submenu = menu as? LazySecretSubmenu {
            addCopyItems(to: submenu)
            return
        }
        switch appState.security.stage {
        case .unlocked:
            addRecentSecrets(to: menu)
            menu.addItem(.separator())
            menu.addItem(makeItem(
                String(localized: "Lock Vault"),
                symbol: "lock.fill",
                action: #selector(lockVault)
            ))
            menu.addItem(.separator())
        case .locked:
            menu.addItem(makeItem(
                String(localized: "Unlock Vault…"),
                symbol: "lock.open.fill",
                action: #selector(unlockVault)
            ))
            menu.addItem(.separator())
        case .setup:
            break
        }
        addCommandLineItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(makeItem(
            String(localized: "Open Lockbox"),
            symbol: "macwindow",
            action: #selector(openApp)
        ))
        menu.addItem(makeItem(
            String(localized: "Settings…"),
            symbol: "gearshape",
            action: #selector(showSettings)
        ))
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(lockVault) || !appState.isBusy
    }

    private func addRecentSecrets(to menu: NSMenu) {
        let secrets = appState.library.recentSecrets.prefix(Self.recentSecretLimit)
        menu.addItem(.sectionHeader(title: String(localized: "Recent")))
        if secrets.isEmpty {
            menu.addItem(Self.plainItem(String(localized: "No secrets yet")))
        }
        let showsSpace = appState.library.usesSeveralSpaces
        for summary in secrets {
            let item = NSMenuItem(title: summary.title, action: nil, keyEquivalent: "")
            item.image = Self.menuSymbol(summary.secretType.symbol, color: NSColor(summary.secretType.tint))
            let badge = [showsSpace ? summary.space : nil, summary.environment.badgeLabel]
                .compactMap { $0 }
                .joined(separator: " · ")
            item.badge = badge.isEmpty ? nil : NSMenuItemBadge(string: badge)
            let submenu = LazySecretSubmenu(secretId: summary.id)
            submenu.delegate = self
            item.submenu = submenu
            menu.addItem(item)
        }
    }

    private var commandLineStatus: String {
        if !appState.cliAccess.isEnabled {
            return String(localized: "Command line: off")
        }
        if appState.cliApproval.isPrompting {
            return String(localized: "Command line: waiting for approval")
        }
        return appState.cliApproval.hasApprovedCaller
            ? String(localized: "Command line: allowed")
            : String(localized: "Command line: on, nothing approved yet")
    }

    private func addCommandLineItems(to menu: NSMenu) {
        menu.addItem(Self.plainItem(commandLineStatus))
        guard appState.cliAccess.isEnabled else { return }
        if appState.cliApproval.hasApprovedCaller {
            menu.addItem(makeItem(
                String(localized: "Revoke Access"),
                symbol: "hand.raised",
                action: #selector(revokeCommandLineAccess)
            ))
        }
        let recent = NSMenuItem(title: String(localized: "Recent Access"), action: nil, keyEquivalent: "")
        recent.image = Self.menuSymbol("clock.arrow.circlepath")
        let submenu = NSMenu()
        let entries = appState.cliAccessLog.entries
        if entries.isEmpty {
            submenu.addItem(Self.plainItem(String(localized: "Nothing yet")))
        } else {
            for entry in entries {
                let time = entry.date.formatted(date: .omitted, time: .shortened)
                let reason = entry.reason.map { "  " + CLIRequestSummary.reasonLine($0) } ?? ""
                submenu.addItem(Self.plainItem("\(time)  \(entry.command)  \(entry.title)\(reason)"))
            }
            submenu.addItem(.separator())
            submenu.addItem(makeItem(
                String(localized: "Clear"),
                symbol: "xmark.circle",
                action: #selector(clearCommandLineLog)
            ))
        }
        recent.submenu = submenu
        menu.addItem(recent)
    }

    private static func plainItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func addCopyItems(to menu: LazySecretSubmenu) {
        guard let secret = unlockedSecret(id: menu.secretId) else { return }
        let fields = secret.editorFields
        for (index, field) in fields.enumerated() {
            menu.addItem(makeItem(
                field.displayName,
                symbol: "square.on.square",
                action: #selector(copySecretValue(_:)),
                target: CopyTarget(secretId: secret.id, kind: .field(index))
            ))
            if field.totpConfig != nil {
                menu.addItem(makeItem(
                    String(localized: "Copy Code"),
                    symbol: "clock",
                    action: #selector(copySecretValue(_:)),
                    target: CopyTarget(secretId: secret.id, kind: .totp(index))
                ))
            }
        }
        if fields.count > 1 {
            menu.addItem(.separator())
            menu.addItem(makeItem(
                String(localized: "Copy All"),
                symbol: "doc.on.doc",
                action: #selector(copySecretValue(_:)),
                target: CopyTarget(secretId: secret.id, kind: .all)
            ))
        }
    }

    private func unlockedSecret(id: String) -> Secret? {
        guard appState.security.stage == .unlocked else { return nil }
        return try? appState.library.secret(id: id)
    }

    private static func menuSymbol(_ name: String, color: NSColor? = nil) -> NSImage? {
        NSImage.symbol(name, pointSize: 12, weight: .medium, color: color)
    }

    private func makeItem(
        _ title: String,
        symbol: String,
        action: Selector,
        target: CopyTarget? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = target
        item.image = Self.menuSymbol(symbol)
        return item
    }

    @objc private func copySecretValue(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? CopyTarget,
              let secret = unlockedSecret(id: target.secretId)
        else { return }
        let fields = secret.editorFields
        switch target.kind {
        case .field(let index):
            guard fields.indices.contains(index) else { return }
            appState.copyText(fields[index].value, label: fields[index].displayName)
        case .totp(let index):
            guard fields.indices.contains(index), let config = fields[index].totpConfig else { return }
            appState.copyOneTimeCode(config)
        case .all:
            appState.copyAllFields(of: secret)
        }
    }

    @objc private func lockVault() {
        guard !appState.isBusy else { return }
        NSApp.activate(ignoringOtherApps: true)
        appState.lock()
    }

    @objc private func unlockVault() {
        presentUnlock()
    }

    @objc private func revokeCommandLineAccess() {
        appState.cliApproval.reset()
    }

    @objc private func clearCommandLineLog() {
        appState.cliAccessLog.clear()
    }

    @objc private func openApp() {
        openWindow()
    }

    @objc private func showSettings() {
        openSettings()
    }
}
