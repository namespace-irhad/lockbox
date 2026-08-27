import Foundation

final class EditorStore: ObservableObject {
    @Published var draft = Draft.empty
    @Published var showingHistory = false
    var focusTitleOnNextLoad = false

    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    var isDirty: Bool {
        draft.isDirty(against: appState.library.selected)
    }

    var canCopyAll: Bool {
        draft.fields.contains {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.value.isEmpty
        }
    }

    func load(from secret: Secret) {
        draft = .from(secret)
    }

    func reset() {
        draft = .empty
    }

    func applyPastedText(_ text: String) {
        if draft.secretType.usesTextEditor {
            draft.body = text
            return
        }
        if let parsed = EnvFormat.parse(text) {
            draft.fields = parsed
            return
        }
        let trimmedName = draft.fields.count == 1
            ? draft.fields[0].name.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let name = trimmedName.isEmpty ? "secret" : trimmedName
        let hidden = draft.fields.first?.hidden ?? true
        draft.fields = [EditorField(name: name, value: text, hidden: hidden)]
    }

    static func textForCopy(type: SecretType, fields: [EditorField]) -> String {
        if type.usesTextEditor, fields.count == 1 {
            return fields[0].value
        }
        return EnvFormat.encode(fields)
    }
}
