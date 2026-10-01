import AppKit
import SwiftUI

final class StatusItemController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    static let enabledKey = "menuBarEnabled"

    private struct FieldRef {
        enum Kind {
            case field(Int)
            case totp(Int)
            case all
        }

        let secretId: String
        let kind: Kind
    }

    /// Submenu whose items are built (and the secret decrypted) only when it opens.
    private final class SecretSubmenu: NSMenu {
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
    private var statusItem: NSStatusItem?
    private var defaultsObserver: DefaultsChangeObserver?

    init(appState: AppState, openWindow: @escaping () -> Void) {
        self.appState = appState
        self.openWindow = openWindow
        super.init()
        apply()
        defaultsObserver = DefaultsChangeObserver { [weak self] in
            self?.apply()
        }
    }

    private var enabled: Bool {
        DockVisibility.hidden
            || (UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true)
    }

    private func apply() {
        if enabled, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(
                systemSymbolName: "lock.fill",
                accessibilityDescription: "Lockbox"
            )?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        } else if !enabled, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let submenu = menu as? SecretSubmenu {
            populateFields(submenu)
            return
        }
        if appState.security.stage == .unlocked {
            let secrets = Array(appState.library.secrets.prefix(10))
            menu.addItem(.sectionHeader(title: String(localized: "Recent")))
            if secrets.isEmpty {
                let empty = NSMenuItem(
                    title: String(localized: "No secrets"),
                    action: nil,
                    keyEquivalent: ""
                )
                empty.isEnabled = false
                menu.addItem(empty)
            }
            for summary in secrets {
                let item = NSMenuItem(title: summary.title, action: nil, keyEquivalent: "")
                item.image = symbolImage(
                    summary.secretType.symbol,
                    color: NSColor(summary.secretType.tint)
                )
                item.badge = NSMenuItemBadge(string: summary.environment.label)
                let submenu = SecretSubmenu(secretId: summary.id)
                submenu.delegate = self
                item.submenu = submenu
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(makeItem(
                String(localized: "Lock Vault"),
                symbol: "lock.fill",
                action: #selector(lockVault)
            ))
        } else {
            menu.addItem(makeItem(
                String(localized: "Unlock Lockbox"),
                symbol: "lock.open.fill",
                action: #selector(openApp)
            ))
        }
        menu.addItem(.separator())
        menu.addItem(makeItem(
            String(localized: "Open Lockbox"),
            symbol: "macwindow",
            action: #selector(openApp)
        ))
        menu.addItem(makeItem(
            String(localized: "Settings…"),
            symbol: "gearshape",
            action: #selector(openSettings)
        ))
    }

    private func symbolImage(_ name: String, color: NSColor? = nil) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        var configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if let color {
            configuration = configuration.applying(.init(paletteColors: [color]))
        }
        return image?.withSymbolConfiguration(configuration)
    }

    private func populateFields(_ menu: SecretSubmenu) {
        guard appState.security.stage == .unlocked,
              let secret = try? appState.session.require().getSecret(id: menu.secretId)
        else { return }
        let fields = secret.editorFields
        for (index, field) in fields.enumerated() {
            menu.addItem(makeItem(
                field.displayName,
                symbol: "square.on.square",
                action: #selector(copyField(_:)),
                represented: FieldRef(secretId: secret.id, kind: .field(index))
            ))
            if TOTP.config(for: field) != nil {
                menu.addItem(makeItem(
                    String(localized: "Copy Code"),
                    symbol: "clock",
                    action: #selector(copyField(_:)),
                    represented: FieldRef(secretId: secret.id, kind: .totp(index))
                ))
            }
        }
        if fields.count > 1 {
            menu.addItem(.separator())
            menu.addItem(makeItem(
                String(localized: "Copy All"),
                symbol: "doc.on.doc",
                action: #selector(copyField(_:)),
                represented: FieldRef(secretId: secret.id, kind: .all)
            ))
        }
    }

    private func makeItem(
        _ title: String,
        symbol: String,
        action: Selector,
        represented: FieldRef? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = represented
        item.image = symbolImage(symbol)
        return item
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow()
        NSApp.sendAction(
            #selector(MainWindowController.openSettings(_:)),
            to: nil,
            from: nil
        )
    }

    @objc private func copyField(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? FieldRef,
              appState.security.stage == .unlocked,
              let secret = try? appState.session.require().getSecret(id: ref.secretId)
        else { return }
        let fields = secret.editorFields
        switch ref.kind {
        case .field(let index):
            guard fields.indices.contains(index) else { return }
            appState.copyTransient(fields[index].value, label: fields[index].displayName)
        case .totp(let index):
            guard fields.indices.contains(index),
                  let config = TOTP.config(for: fields[index])
            else { return }
            appState.copyTransient(TOTP.code(config), label: String(localized: "One-time code"))
        case .all:
            appState.copyTransient(
                Draft.textForCopy(type: secret.secretType, fields: fields),
                label: String(localized: "All fields")
            )
        }
    }

    @objc private func lockVault() {
        guard !appState.isBusy else { return }
        NSApp.activate(ignoringOtherApps: true)
        appState.lock()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(lockVault) || !appState.isBusy
    }

    @objc private func openApp() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow()
    }
}
