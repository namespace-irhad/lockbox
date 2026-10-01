import Foundation

final class EditorStore: ObservableObject {
    @Published var draft = Draft.empty
    @Published var showingHistory = false
    var focusTitleOnNextLoad = false
    private var loadedSecretId: String?

    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    var isDirty: Bool {
        draft.isDirty(against: appState.library.selected)
    }

    var canSave: Bool {
        guard let selected = appState.library.selected, selected.deletedAt == nil else { return false }
        return isDirty && !draft.title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var canCopyAll: Bool {
        draft.fields.contains {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.value.isEmpty
        }
    }

    func load(from secret: Secret) {
        let ids = secret.id == loadedSecretId ? draft.fields.map(\.id) : []
        loadedSecretId = secret.id
        draft = .from(secret, keepingIds: ids)
    }

    func reset() {
        loadedSecretId = nil
        draft = .empty
    }

    func applyPastedText(_ text: String) {
        if draft.secretType.usesTextEditor {
            draft.body = text
            return
        }
        if let parsed = EnvFormat.parse(text) {
            draft.fields = merging(parsed, into: draft.fields)
            return
        }
        if draft.fields.count == 1 {
            draft.fields[0].value = text
            return
        }
        let hidden = draft.fields.first?.hidden ?? true
        draft.fields = [EditorField(name: "secret", value: text, hidden: hidden)]
    }

    /// Keeps the id, name and hidden flag of fields whose name still matches a pasted key,
    /// and keeps unnamed rows, which the .env text can't carry.
    private func merging(_ parsed: [EditorField], into existing: [EditorField]) -> [EditorField] {
        var unmatched = existing.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let merged = parsed.map { row -> EditorField in
            let match = unmatched.firstIndex {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == row.name
            } ?? unmatched.firstIndex { EnvFormat.sanitizeKey($0.name) == row.name }
            guard let match else { return row }
            var field = unmatched.remove(at: match)
            field.value = row.value
            return field
        }
        let unnamed = existing.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.value.isEmpty
        }
        return merged + unnamed
    }
}
