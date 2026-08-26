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
        let title = name.isEmpty ? "this secret" : name
        alert.messageText = "Save changes to “\(title)”?"
        alert.informativeText = "Your edits will be lost if you don’t save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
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
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard present(alert) == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func confirmDelete(name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete “\(name)”?"
        alert.informativeText = "This cannot be undone."
        alert.alertStyle = .warning
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return present(alert) == .alertFirstButtonReturn
    }

    static func confirmRecoverySetup() -> Bool? {
        let alert = NSAlert()
        alert.messageText = "Set up a recovery key?"
        alert.informativeText = "Without one, a forgotten master password means this vault is gone for good. You can also do this later in Settings."
        alert.addButton(withTitle: "Set Up")
        alert.addButton(withTitle: "Later")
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
        alert.messageText = "Generate a new recovery key?"
        alert.informativeText = "Your current recovery key stops working immediately."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Generate")
        alert.addButton(withTitle: "Cancel")
        return present(alert) == .alertFirstButtonReturn
    }
}
