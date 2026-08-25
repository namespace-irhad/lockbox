import AppKit

enum UnsavedChoice {
    case save
    case discard
    case cancel
}

enum MacAlerts {
    static func unsaved(name: String) -> UnsavedChoice {
        let alert = NSAlert()
        let title = name.isEmpty ? "this secret" : name
        alert.messageText = "Save changes to “\(title)”?"
        alert.informativeText = "Your edits will be lost if you don’t save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    static func confirmDelete(name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete “\(name)”?"
        alert.informativeText = "This cannot be undone."
        alert.alertStyle = .warning
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
