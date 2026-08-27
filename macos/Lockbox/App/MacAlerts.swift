import AppKit

enum UnsavedChoice {
    case save
    case discard
    case cancel
}

enum MacAlerts {
    private(set) static var isPresenting = false

    private static func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        isPresenting = true
        defer { isPresenting = false }
        return alert.runModal()
    }

    static func unsaved(name: String) -> UnsavedChoice {
        let alert = NSAlert()
        let title = name.isEmpty ? String(localized: "this secret") : name
        alert.messageText = String(localized: "Save changes to “\(title)”?")
        alert.informativeText = String(localized: "Your edits will be lost if you don’t save them.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        switch present(alert) {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    static func promptText(title: String, message: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard present(alert) == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func info(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        _ = present(alert)
    }

    static func confirmRestore() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restore from this backup?")
        alert.informativeText = String(localized: "Your current vault is kept beside the restored one as a safety copy. The restored vault unlocks with its own master password or recovery key.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Restore"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return present(alert) == .alertFirstButtonReturn
    }

    static func confirmDeleteForever(name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete “\(name)” forever?")
        alert.informativeText = String(localized: "This cannot be undone.")
        alert.alertStyle = .warning
        let delete = alert.addButton(withTitle: String(localized: "Delete Forever"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        return present(alert) == .alertFirstButtonReturn
    }

    static func confirmEmptyTrash(count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Empty the Trash?")
        alert.informativeText = String(localized: "This permanently deletes \(count) secret(s). This cannot be undone.")
        alert.alertStyle = .warning
        let delete = alert.addButton(withTitle: String(localized: "Empty Trash"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        return present(alert) == .alertFirstButtonReturn
    }

    static func confirmRecoverySetup() -> Bool? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Set up a recovery key?")
        alert.informativeText = String(localized: "Without one, a forgotten master password means this vault is gone for good. You can also do this later in Settings.")
        alert.addButton(withTitle: String(localized: "Set Up"))
        alert.addButton(withTitle: String(localized: "Later"))
        switch present(alert) {
        case .alertFirstButtonReturn:
            return true
        case .alertSecondButtonReturn:
            return false
        default:
            return nil
        }
    }

    static func confirmRegenerateRecovery() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Generate a new recovery key?")
        alert.informativeText = String(localized: "Your current recovery key stops working immediately.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Generate"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return present(alert) == .alertFirstButtonReturn
    }
}
