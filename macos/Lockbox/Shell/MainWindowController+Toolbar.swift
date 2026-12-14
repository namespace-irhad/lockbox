import AppKit
import SwiftUI

private extension NSToolbarItem.Identifier {
    static let newSecret = NSToolbarItem.Identifier("newSecret")
    static let lockVault = NSToolbarItem.Identifier("lockVault")
    static let search = NSToolbarItem.Identifier("search")
}

extension MainWindowController: NSToolbarDelegate, NSToolbarItemValidation {
    func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "LockboxToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        return toolbar
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == .lockVault {
            return appState.security.stage == .unlocked && !appState.isBusy
        }
        return true
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .newSecret, .flexibleSpace, .search, .lockVault]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case .newSecret:
            return newSecretItem()
        case .lockVault:
            return lockVaultItem()
        case .search:
            return searchToolbarItem()
        default:
            return nil
        }
    }

    private func newSecretItem() -> NSToolbarItem {
        let label = String(localized: "New Secret")
        let item = NSMenuToolbarItem(itemIdentifier: .newSecret)
        item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: label)
        item.label = label
        item.toolTip = label
        item.isBordered = true
        item.showsIndicator = false
        item.menu = MainMenu.templateMenu()
        return item
    }

    private func lockVaultItem() -> NSToolbarItem {
        let label = String(localized: "Lock Vault")
        let item = NSToolbarItem(itemIdentifier: .lockVault)
        item.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: label)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.isBordered = true
        item.target = self
        item.action = #selector(lockVault(_:))
        return item
    }

    private func searchToolbarItem() -> NSToolbarItem {
        let item = NSSearchToolbarItem(itemIdentifier: .search)
        item.label = String(localized: "Search")
        item.preferredWidthForSearchField = 190
        item.searchField.placeholderString = String(localized: "Search")
        item.searchField.sendsSearchStringImmediately = true
        item.searchField.sendsWholeSearchString = false
        item.searchField.target = self
        item.searchField.action = #selector(searchChanged(_:))
        item.searchField.delegate = self
        item.searchField.stringValue = appState.library.searchQuery
        searchItem = item
        return item
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        withTransaction(\.disablesAnimations, true) {
            appState.library.searchQuery = sender.stringValue
        }
    }
}

extension MainWindowController: NSSearchFieldDelegate {
    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard control === searchItem?.searchField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            guard control.stringValue.isEmpty else { return false }
            window?.makeFirstResponder(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            guard let first = appState.library.visibleSecrets.first else { return true }
            appState.trySelect(first.id)
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }
}
