import AppKit

enum UnsavedChoice {
    case save
    case discard
    case cancel
}

enum RecoverySetupChoice {
    case setUp
    case later
    case dismissed
}

enum AccessChoice {
    case allow
    case deny
    case dismissed
}

@MainActor
enum MacAlerts {
    private(set) static var isPresenting = false

    static func runAbortableModal(_ alert: NSAlert) -> NSApplication.ModalResponse {
        isPresenting = true
        defer { isPresenting = false }
        return alert.runModal()
    }

    static func unsaved(name: String) -> UnsavedChoice {
        let alert = NSAlert()
        alert.messageText = String(localized: "Save changes to “\(displayName(name))”?")
        alert.informativeText = String(localized: "Your edits will be lost if you don’t save them.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        switch runAbortableModal(alert) {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    static func confirmDiscard(name: String) -> Bool {
        confirm(
            title: String(localized: "Discard changes to “\(displayName(name))”?"),
            message: String(localized: "Your edits will be lost."),
            action: String(localized: "Discard"),
            destructive: true
        )
    }

    private static func displayName(_ name: String) -> String {
        name.isEmpty ? String(localized: "this secret") : name
    }

    static func promptText(title: String, message: String, initial: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard runAbortableModal(alert) == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func promptNewFolder(message: String = String(localized: "Name the folder.")) -> String? {
        promptText(title: String(localized: "New Folder"), message: message)
    }

    static func info(title: String, message: String = "") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        _ = runAbortableModal(alert)
    }

    static func confirm(
        title: String,
        message: String,
        action: String,
        cancel: String = String(localized: "Cancel"),
        destructive: Bool = false
    ) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        let confirmButton = alert.addButton(withTitle: action)
        confirmButton.hasDestructiveAction = destructive
        alert.addButton(withTitle: cancel)
        return runAbortableModal(alert) == .alertFirstButtonReturn
    }

    static func confirmRestore() -> Bool {
        confirm(
            title: String(localized: "Restore from this backup?"),
            message: String(localized: "Your current vault is kept beside the restored one as a safety copy. The restored vault unlocks with its own master password or recovery key."),
            action: String(localized: "Restore")
        )
    }

    static func confirmDeleteForever(name: String) -> Bool {
        confirm(
            title: String(localized: "Delete “\(name)” forever?"),
            message: String(localized: "This cannot be undone."),
            action: String(localized: "Delete Forever"),
            destructive: true
        )
    }

    static func confirmEmptyTrash(count: Int) -> Bool {
        confirm(
            title: String(localized: "Empty the Trash?"),
            message: String(localized: "This permanently deletes \(count) secrets. This cannot be undone."),
            action: String(localized: "Empty Trash"),
            destructive: true
        )
    }

    static func confirmRecoverySetup() -> RecoverySetupChoice {
        let alert = NSAlert()
        alert.messageText = String(localized: "Set up a recovery key?")
        alert.informativeText = String(localized: "Without one, a forgotten master password means this vault is gone for good. You can also do this later in Settings.")
        alert.addButton(withTitle: String(localized: "Set Up"))
        alert.addButton(withTitle: String(localized: "Later"))
        switch runAbortableModal(alert) {
        case .alertFirstButtonReturn:
            return .setUp
        case .alertSecondButtonReturn:
            return .later
        default:
            return .dismissed
        }
    }

    static func confirmRegenerateRecovery() -> Bool {
        confirm(
            title: String(localized: "Generate a new recovery key?"),
            message: String(localized: "Your current recovery key stops working immediately."),
            action: String(localized: "Replace Key"),
            destructive: true
        )
    }

    static func confirmCommandLineAccess(path: String, allowsChanges: Bool) -> AccessChoice {
        let name = (path as NSString).lastPathComponent
        let grant = allowsChanges
            ? String(localized: "It will be able to read and change secrets in your vault until Lockbox locks. Any program you run can use it.")
            : String(localized: "It will be able to read secrets in your vault until Lockbox locks. Any program you run can use it.")
        return askToAllow(
            title: String(localized: "Allow “\(name)” to access Lockbox?"),
            message: "\(grant)\n\n\(path)"
        )
    }

    static func confirmProjectFile(directory: String, lines: [String], environment: String?) -> AccessChoice {
        let request = String(localized: "A command run in \(directory) asks for the secrets below. Allow it only if you trust this project. Allowing lasts until Lockbox locks or the file changes.")
        let scope = [
            String(localized: "This file maps \(lines.count) variables."),
            environment.map { String(localized: "The secrets come from the “\($0)” environment.") },
        ]
        return askToAllow(
            title: String(localized: "Use the .lockbox file in this folder?"),
            message: "\(request)\n\n\(scope.compactMap { $0 }.joined(separator: " "))",
            listing: lines
        )
    }

    private static func askToAllow(title: String, message: String, listing: [String] = []) -> AccessChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        if !listing.isEmpty {
            alert.accessoryView = scrollingText(listing)
        }
        alert.addButton(withTitle: String(localized: "Deny"))
        alert.addButton(withTitle: String(localized: "Allow"))
        switch runAbortableModal(alert) {
        case .alertFirstButtonReturn:
            return .deny
        case .alertSecondButtonReturn:
            return .allow
        default:
            return .dismissed
        }
    }

    private static func scrollingText(_ lines: [String]) -> NSView {
        let lineHeight: CGFloat = 16
        let visibleLines = 12
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(
            x: 0,
            y: 0,
            width: 420,
            height: CGFloat(min(lines.count, visibleLines) + 1) * lineHeight
        )
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.string = lines.joined(separator: "\n")
            text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            text.isEditable = false
            text.textContainerInset = NSSize(width: 4, height: 6)
        }
        return scroll
    }
}
