import Combine
import Foundation

@MainActor
final class EditorStore: ObservableObject {
    @Published var draft = Draft()
    @Published var showingHistory = false
    @Published var showingPaste = false
    @Published private(set) var titleFocusRequests = 0
    @Published private(set) var untouchedNewDraft: Draft?
    @Published private(set) var resetCount = 0
    @Published private(set) var addedFieldId: UUID?
    private(set) lazy var pendingPlacement = $untouchedNewDraft
        .combineLatest($draft) { untouched, draft in untouched == nil ? nil : draft.placement }
        .removeDuplicates()
    private var loadedSecretId: String?
    private var focusedFieldId: UUID?

    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    var isNew: Bool {
        untouchedNewDraft != nil
    }

    var isDirty: Bool {
        if let untouchedNewDraft {
            return draft != untouchedNewDraft
        }
        return draft.isDirty(against: appState.library.selected)
    }

    var canSave: Bool {
        guard canEdit else { return false }
        return (isNew || isDirty) && !draft.title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var canCopyAll: Bool {
        draft.fields.contains { !$0.trimmedName.isEmpty || !$0.value.isEmpty }
    }

    var canEditFields: Bool {
        canEdit && !draft.secretType.usesTextEditor
    }

    var isEditingFieldValue: Bool {
        focusedFieldId != nil
    }

    private var canEdit: Bool {
        isNew || appState.library.selected?.isTrashed == false
    }

    func beginNew(_ draft: Draft) {
        loadedSecretId = nil
        addedFieldId = nil
        untouchedNewDraft = draft
        self.draft = draft
        titleFocusRequests += 1
    }

    func setTitle(_ title: String) {
        if isNew {
            draft.retitleRenamingStarterField(title)
        } else {
            draft.title = title
        }
    }

    func changeType(to type: SecretType) {
        draft.changeType(to: type, renamingStarterField: isNew)
    }

    func addField() {
        let field = EditorField(name: "", value: "", hidden: true)
        addedFieldId = field.id
        draft.fields.append(field)
    }

    func setFieldFocused(_ focused: Bool, id: UUID) {
        if focused {
            focusedFieldId = id
        } else if focusedFieldId == id {
            focusedFieldId = nil
        }
    }

    func canMoveFocusedField(by offset: Int) -> Bool {
        guard canEditFields, let index = draft.fields.firstIndex(where: { $0.id == focusedFieldId })
        else { return false }
        return draft.fields.indices.contains(index + offset)
    }

    func moveFocusedField(by offset: Int) {
        guard let focusedFieldId else { return }
        draft.moveField(id: focusedFieldId, by: offset)
    }

    func load(from secret: Secret) {
        let previous = secret.id == loadedSecretId ? draft.fields : []
        let fieldIds = zip(previous, secret.fields).map { field, saved in
            field.secretField == saved ? field.id : UUID()
        }
        loadedSecretId = secret.id
        untouchedNewDraft = nil
        addedFieldId = nil
        draft = .from(secret, reusingFieldIds: fieldIds)
    }

    func reset() {
        loadedSecretId = nil
        addedFieldId = nil
        untouchedNewDraft = nil
        focusedFieldId = nil
        showingPaste = false
        showingHistory = false
        resetCount += 1
        draft = Draft()
    }
}
