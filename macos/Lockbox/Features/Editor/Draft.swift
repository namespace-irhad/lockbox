import Foundation

struct Draft: Equatable {
    var title = ""
    var project = "Personal"
    var environment: Environment = .development
    var secretType: SecretType = .secureItem
    var fields: [EditorField] = []
    var notes = ""
    var url = ""
    var expiresAt: String?

    static let empty = Draft()

    var primaryField: EditorField? {
        fields.first { !$0.value.isEmpty }
    }

    static func from(_ secret: Secret) -> Draft {
        Draft(
            title: secret.title,
            project: secret.project,
            environment: secret.environment,
            secretType: secret.secretType,
            fields: secret.editorFields,
            notes: secret.notes,
            url: secret.url,
            expiresAt: secret.expiresAt
        )
    }

    mutating func changeType(to type: SecretType) {
        if title == secretType.defaultTitle {
            title = type.defaultTitle
        }
        secretType = type
    }

    func isDirty(against secret: Secret?) -> Bool {
        guard let secret else { return false }
        let fieldsMatch = fields.count == secret.fields.count
            && zip(fields, secret.fields).allSatisfy {
                $0.name == $1.name && $0.value == $1.value && $0.hidden == $1.hidden
            }
        return title != secret.title
            || project != secret.project
            || environment != secret.environment
            || secretType != secret.secretType
            || notes != secret.notes
            || url != secret.url
            || expiresAt != secret.expiresAt
            || !fieldsMatch
    }

    func toSecretDraft(id: String?) -> SecretDraft {
        SecretDraft(
            id: id,
            title: title,
            project: project,
            environment: environment,
            secretType: secretType,
            fields: fields.map(\.secretField),
            notes: notes,
            url: url,
            expiresAt: expiresAt
        )
    }

    private var defaultFieldName: String {
        secretType == .sshKey ? "key" : "content"
    }

    var body: String {
        get {
            if fields.count == 1 {
                return fields[0].value
            }
            return EnvFormat.encode(fields)
        }
        set {
            if fields.count == 1 {
                fields[0].value = newValue
                return
            }
            fields = [EditorField(name: defaultFieldName, value: newValue, hidden: true)]
        }
    }

    var bodyHidden: Bool {
        get { fields.first?.hidden ?? true }
        set {
            if fields.isEmpty {
                fields = [EditorField(name: defaultFieldName, value: "", hidden: newValue)]
            } else {
                fields[0].hidden = newValue
            }
        }
    }
}

extension Secret {
    func makeDraft(
        id: String?,
        title: String? = nil,
        project: String? = nil,
        fields: [SecretField]? = nil
    ) -> SecretDraft {
        SecretDraft(
            id: id,
            title: title ?? self.title,
            project: project ?? self.project,
            environment: environment,
            secretType: secretType,
            fields: fields ?? self.fields,
            notes: notes,
            url: url,
            expiresAt: expiresAt
        )
    }

    var editorFields: [EditorField] {
        fields.map(EditorField.init)
    }

    var primaryField: EditorField? {
        editorFields.first { !$0.value.isEmpty }
    }
}
