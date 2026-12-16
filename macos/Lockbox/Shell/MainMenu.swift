import AppKit
import Sparkle

@MainActor
final class MainMenu: NSObject, NSMenuDelegate {
    private static let backspaceKey = "\u{8}"
    private static let upArrowKey = "\u{F700}"
    private static let downArrowKey = "\u{F701}"

    private static let appWideActions: Set<Selector> = [
        #selector(MainWindowController.openSettings(_:)),
        #selector(MainWindowController.lockVault(_:)),
        #selector(MainWindowController.newSecret(_:)),
        #selector(MainWindowController.newFromTemplate(_:)),
        #selector(MainWindowController.quickOpen(_:)),
        #selector(MainWindowController.backupVault(_:)),
        #selector(MainWindowController.restoreVault(_:)),
        #selector(MainWindowController.setUpCommandLine(_:)),
    ]

    func make(appWideTarget: MainWindowController, updater: SPUStandardUpdaterController) -> NSMenu {
        let menu = NSMenu()
        let windowMenu = windowMenu()
        let helpMenu = helpMenu()
        for submenu in [appMenu(updater: updater), fileMenu(), editMenu(), viewMenu(), windowMenu, helpMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        Self.aim(menu, at: appWideTarget)
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
        return menu
    }

    private static func aim(_ menu: NSMenu, at target: MainWindowController) {
        for item in menu.items {
            if let action = item.action, appWideActions.contains(action) {
                item.target = target
            }
            if let submenu = item.submenu {
                aim(submenu, at: target)
            }
        }
    }

    static func templateMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, type) in SecretType.allCases.enumerated() {
            let item = NSMenuItem(
                title: type.singular,
                action: #selector(MainWindowController.newFromTemplate(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            item.image = type.menuIcon
            menu.addItem(item)
        }
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.first { $0.action == #selector(NSText.copy(_:)) }?.title = String(localized: "Copy")
    }

    private func appMenu(updater: SPUStandardUpdaterController) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(
            withTitle: String(localized: "About Lockbox"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(
            withTitle: String(localized: "Check for Updates…"),
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: ""
        ).target = updater
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Settings…"),
            action: #selector(MainWindowController.openSettings(_:)),
            keyEquivalent: ","
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Lock Vault"),
            action: #selector(MainWindowController.lockVault(_:)),
            keyEquivalent: "l"
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Hide Lockbox"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        menu.addItem(
            String(localized: "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            key: "h",
            modifiers: [.command, .option]
        )
        menu.addItem(
            withTitle: String(localized: "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Lockbox"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }

    private func fileMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "File"))
        menu.addItem(
            withTitle: String(localized: "New Secret"),
            action: #selector(MainWindowController.newSecret(_:)),
            keyEquivalent: "n"
        )
        let templateItem = NSMenuItem(title: String(localized: "New from Template"), action: nil, keyEquivalent: "")
        templateItem.submenu = Self.templateMenu()
        menu.addItem(templateItem)
        menu.addItem(
            withTitle: String(localized: "Duplicate"),
            action: #selector(MainWindowController.duplicateSecret(_:)),
            keyEquivalent: "d"
        )
        menu.addItem(
            withTitle: String(localized: "History…"),
            action: #selector(MainWindowController.showHistory(_:)),
            keyEquivalent: "y"
        )
        menu.addItem(
            withTitle: String(localized: "Save"),
            action: #selector(MainWindowController.saveSecret(_:)),
            keyEquivalent: "s"
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Add to Favorites"),
            action: #selector(MainWindowController.toggleFavorite(_:)),
            key: "d",
            modifiers: [.command, .shift]
        )
        menu.addItem(
            withTitle: String(localized: "Move to Archive"),
            action: #selector(MainWindowController.toggleArchived(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Back Up Vault…"),
            action: #selector(MainWindowController.backupVault(_:)),
            keyEquivalent: ""
        )
        menu.addItem(
            withTitle: String(localized: "Restore from Backup…"),
            action: #selector(MainWindowController.restoreVault(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Move to Trash"),
            action: #selector(MainWindowController.deleteSecret(_:)),
            key: Self.backspaceKey,
            modifiers: [.command]
        )
        menu.addItem(
            withTitle: String(localized: "Empty Trash…"),
            action: #selector(MainWindowController.emptyTrash(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Close Window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        return menu
    }

    private func editMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.delegate = self
        menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(
            withTitle: String(localized: "Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Copy All"),
            action: #selector(MainWindowController.copyAll(_:)),
            key: "c",
            modifiers: [.command, .shift]
        )
        menu.addItem(
            String(localized: "Copy One-Time Code"),
            action: #selector(MainWindowController.copyTOTP(_:)),
            key: "c",
            modifiers: [.command, .option]
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Paste .env…"),
            action: #selector(MainWindowController.pasteEnv(_:)),
            key: "v",
            modifiers: [.command, .shift]
        )
        menu.addItem(
            String(localized: "Add Field"),
            action: #selector(MainWindowController.addField(_:)),
            key: "n",
            modifiers: [.command, .shift]
        )
        menu.addItem(
            String(localized: "Move Field Up"),
            action: #selector(MainWindowController.moveFieldUp(_:)),
            key: Self.upArrowKey,
            modifiers: [.command, .option]
        )
        menu.addItem(
            String(localized: "Move Field Down"),
            action: #selector(MainWindowController.moveFieldDown(_:)),
            key: Self.downArrowKey,
            modifiers: [.command, .option]
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Search"),
            action: #selector(MainWindowController.focusSearch(_:)),
            keyEquivalent: "f"
        )
        return menu
    }

    private func viewMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "View"))
        menu.addItem(
            withTitle: String(localized: "Quick Open…"),
            action: #selector(MainWindowController.quickOpen(_:)),
            keyEquivalent: "k"
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Show Sidebar"),
            action: #selector(NSSplitViewController.toggleSidebar(_:)),
            key: "s",
            modifiers: [.command, .control]
        )
        return menu
    }

    private func windowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(
            withTitle: String(localized: "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        menu.addItem(
            withTitle: String(localized: "Zoom"),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Bring All to Front"),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )
        return menu
    }

    private func helpMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Help"))
        menu.addItem(
            withTitle: String(localized: "Lockbox Help"),
            action: #selector(openReadme(_:)),
            keyEquivalent: "?"
        ).target = self
        menu.addItem(
            withTitle: String(localized: "Command-Line Guide"),
            action: #selector(openCommandLineGuide(_:)),
            keyEquivalent: ""
        ).target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Set Up Command Line…"),
            action: #selector(MainWindowController.setUpCommandLine(_:)),
            keyEquivalent: ""
        )
        return menu
    }

    @objc private func openReadme(_ sender: Any?) {
        NSWorkspace.shared.open(AppInfo.readmeURL)
    }

    @objc private func openCommandLineGuide(_ sender: Any?) {
        NSWorkspace.shared.open(AppInfo.commandLineGuideURL)
    }
}

private extension NSMenu {
    func addItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        addItem(item)
    }
}
