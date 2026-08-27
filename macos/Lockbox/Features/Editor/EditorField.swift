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
    init(_ field: SecretField) {
        self.init(name: field.name, value: field.value, hidden: field.hidden)
    }

    var secretField: SecretField {
        SecretField(name: name, value: value, hidden: hidden)
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? String(localized: "Value") : trimmed
    }
}

