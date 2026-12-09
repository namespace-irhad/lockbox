import Foundation

struct EditorField: Identifiable, Equatable {
    let id: UUID
    var name: String
    var value: String
    var hidden: Bool

    init(id: UUID = UUID(), name: String, value: String, hidden: Bool) {
        self.id = id
        self.name = name
        self.value = value
        self.hidden = hidden
    }
}

extension EditorField {
    init(_ field: SecretField, id: UUID = UUID()) {
        self.init(id: id, name: field.name, value: field.value, hidden: field.hidden)
    }

    var secretField: SecretField {
        SecretField(name: name, value: value, hidden: hidden)
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var displayName: String {
        trimmedName.isEmpty ? String(localized: "Value") : trimmedName
    }

    var exportedName: String {
        EnvFormat.sanitizeKey(trimmedName)
    }

    var exportedNameIfDifferent: String? {
        trimmedName.isEmpty || exportedName == trimmedName.uppercased() ? nil : exportedName
    }

    var totpConfig: TOTPConfig? {
        TOTP.config(fieldName: name, value: value)
    }
}

extension Array where Element == EditorField {
    var primary: EditorField? {
        first { $0.hidden && !$0.value.isEmpty } ?? first { !$0.value.isEmpty }
    }
}
