import Foundation

extension AppState {
    var selectedTOTPConfig: TOTPConfig? {
        guard isEditing else { return nil }
        return editor.draft.fields.lazy.compactMap(\.totpConfig).first
    }

    var primaryCopyLabel: String? {
        selectedPrimaryCopy?.label
    }

    private var selectedPrimaryCopy: PrimaryCopy? {
        guard security.stage == .unlocked, isEditing else { return nil }
        return editor.draft.primaryCopy
    }

    func copyText(_ text: String, label: String? = nil, mark: ClipboardService.Mark = .none) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: mark, label: label)
    }

    func copyField(_ field: EditorField) {
        copyText(field.value, label: field.displayName, mark: .field(field.id))
    }

    func copyAll(id: String? = nil) {
        guard let targetId = id, targetId != library.selectedId else {
            copyAllFields(type: editor.draft.secretType, fields: editor.draft.fields, mark: .all)
            return
        }
        session.perform {
            copyAllFields(of: try session.require().getSecret(id: targetId))
        }
    }

    func copyAllFields(of secret: Secret) {
        copyAllFields(type: secret.secretType, fields: secret.editorFields, mark: .none)
    }

    func copyPrimary() {
        guard let primary = selectedPrimaryCopy else { return }
        let mark: ClipboardService.Mark = primary.fieldId.map { .field($0) } ?? .body
        clipboard.copy(primary.value, mark: mark, label: primary.label)
    }

    func copyPrimary(id: String) {
        session.perform {
            guard let primary = try session.require().getSecret(id: id).primaryCopy else { return }
            copyText(primary.value, label: primary.label)
        }
    }

    func copyTOTP() {
        guard let config = selectedTOTPConfig else { return }
        copyOneTimeCode(TOTP.code(config))
    }

    func copyOneTimeCode(_ code: String, isNext: Bool = false, mark: ClipboardService.Mark = .none) {
        let label = isNext ? String(localized: "Next one-time code") : String(localized: "One-time code")
        copyText(code, label: label, mark: mark)
    }

    private func copyAllFields(type: SecretType, fields: [EditorField], mark: ClipboardService.Mark) {
        copyText(
            Draft.textForCopy(type: type, fields: fields),
            label: String(localized: "All fields"),
            mark: mark
        )
    }
}
