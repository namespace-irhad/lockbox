import AppKit
import SwiftUI

final class StatusItemController: NSObject, NSMenuDelegate {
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

    private let appState: AppState
    private let openWindow: () -> Void
    private var statusItem: NSStatusItem?

    init(appState: AppState, openWindow: @escaping () -> Void) {
        self.appState = appState
        self.openWindow = openWindow
        super.init()
        updateVisibility()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private var enabled: Bool {
        DockVisibility.hidden
            || (UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true)
    }

    @objc private func defaultsChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.updateVisibility()
        }
    }

    private func updateVisibility() {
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
                item.submenu = fieldsSubmenu(for: summary)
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

    private func fieldsSubmenu(for summary: SecretSummary) -> NSMenu {
        let menu = NSMenu()
        guard let secret = try? appState.session.require().getSecret(id: summary.id) else {
            return menu
        }
        let fields = secret.fields.map(EditorField.init)
        for (index, field) in fields.enumerated() {
            menu.addItem(makeItem(
                field.displayName,
                symbol: "square.on.square",
                action: #selector(copyField(_:)),
                represented: FieldRef(secretId: summary.id, kind: .field(index))
            ))
            if TOTP.config(for: field) != nil {
                menu.addItem(makeItem(
                    String(localized: "Copy Code"),
                    symbol: "clock",
                    action: #selector(copyField(_:)),
                    represented: FieldRef(secretId: summary.id, kind: .totp(index))
                ))
            }
        }
        if fields.count > 1 {
            menu.addItem(.separator())
            menu.addItem(makeItem(
                String(localized: "Copy All"),
                symbol: "doc.on.doc",
                action: #selector(copyField(_:)),
                represented: FieldRef(secretId: summary.id, kind: .all)
            ))
        }
        return menu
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
        let fields = secret.fields.map(EditorField.init)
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
                EditorStore.textForCopy(type: secret.secretType, fields: fields),
                label: String(localized: "All fields")
            )
        }
    }

    @objc private func lockVault() {
        NSApp.activate(ignoringOtherApps: true)
        appState.lock()
    }

    @objc private func openApp() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow()
    }
}
