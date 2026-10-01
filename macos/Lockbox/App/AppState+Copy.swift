import Foundation

/// What ⌘C / "Copy <label>" copies for a secret: the body for text types, else the first filled field.
struct PrimaryCopy {
    let label: String
    let value: String
    let fieldId: UUID?

    init?(type: SecretType, fields: [EditorField]) {
        if type.usesTextEditor {
            let text = Draft.textForCopy(type: type, fields: fields)
            guard !text.isEmpty else { return nil }
            label = type.bodyLabel
            value = text
            fieldId = nil
            return
        }
        guard let field = fields.first(where: { !$0.value.isEmpty }) else { return nil }
        label = field.displayName
        value = field.value
        fieldId = field.id
    }
}

extension Secret {
    var primaryCopy: PrimaryCopy? {
        PrimaryCopy(type: secretType, fields: editorFields)
    }
}

extension Draft {
    var primaryCopy: PrimaryCopy? {
        PrimaryCopy(type: secretType, fields: fields)
    }
}

extension AppState {
    func copyField(_ field: EditorField) {
        guard !field.value.isEmpty else { return }
        clipboard.copy(field.value, mark: .field(field.id), label: field.displayName)
    }

    func copyPlainText(_ text: String, label: String? = nil) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .all, label: label)
    }

    func copyTransient(_ text: String, label: String? = nil) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .none, label: label)
    }

    func copyAll(id: String? = nil) {
        guard let targetId = id ?? library.selectedId else { return }
        let label = String(localized: "All fields")
        if targetId == library.selectedId {
            let text = Draft.textForCopy(
                type: editor.draft.secretType,
                fields: editor.draft.fields
            )
            copyPlainText(text, label: label)
            return
        }
        session.perform {
            let secret = try self.session.require().getSecret(id: targetId)
            let text = Draft.textForCopy(
                type: secret.secretType,
                fields: secret.editorFields
            )
            self.copyTransient(text, label: label)
        }
    }

    var primaryCopyLabel: String? {
        guard security.stage == .unlocked, library.selectedId != nil else { return nil }
        return editor.draft.primaryCopy?.label
    }

    func copyPrimary() {
        guard security.stage == .unlocked, library.selectedId != nil,
              let primary = editor.draft.primaryCopy
        else { return }
        let mark: ClipboardService.Mark = primary.fieldId.map { .field($0) } ?? .none
        clipboard.copy(primary.value, mark: mark, label: primary.label)
    }

    func copyPrimary(id: String) {
        session.perform {
            let secret = try self.session.require().getSecret(id: id)
            guard let primary = secret.primaryCopy else { return }
            self.copyTransient(primary.value, label: primary.label)
        }
    }

    func copyTOTP() {
        guard let config = selectedTOTPConfig else { return }
        copyTransient(TOTP.code(config), label: String(localized: "One-time code"))
    }
}
