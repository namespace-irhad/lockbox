import Foundation

struct Draft: Equatable {
    struct Placement: Equatable {
        let space: String
        let folder: String
        let secretType: SecretType
    }

    var title = ""
    var space = VaultLimits.defaultSpace
    var folder = VaultLimits.defaultFolder
    var environment: Environment = .none
    var secretType: SecretType = .secureItem
    var fields: [EditorField] = []
    var notes = ""
    var url = ""
    var expiresAt: String?

    static func from(_ secret: Secret, reusingFieldIds ids: [UUID] = []) -> Draft {
        Draft(
            title: secret.title,
            space: secret.space,
            folder: secret.folder,
            environment: secret.environment,
            secretType: secret.secretType,
            fields: secret.fields.enumerated().map { index, field in
                EditorField(field, id: index < ids.count ? ids[index] : UUID())
            },
            notes: secret.notes,
            url: secret.url,
            expiresAt: secret.expiresAt
        )
    }

    static func new(type: SecretType, title: String?, space: String, folder: String) -> Draft {
        let title = title ?? type.defaultTitle
        let starter = EditorField(name: type.starterFieldName(title: title), value: "", hidden: true)
        return Draft(title: title, space: space, folder: folder, secretType: type, fields: [starter])
    }

    var placement: Placement {
        Placement(space: space, folder: folder, secretType: secretType)
    }

    mutating func changeType(to type: SecretType, renamingStarterField: Bool = false) {
        let oldStarterName = starterFieldName
        if title == secretType.defaultTitle {
            title = type.defaultTitle
        }
        secretType = type
        if renamingStarterField {
            renameStarterField(from: oldStarterName)
        }
    }

    mutating func retitleRenamingStarterField(_ newTitle: String) {
        let oldStarterName = starterFieldName
        title = newTitle
        renameStarterField(from: oldStarterName)
    }

    private var starterFieldName: String {
        secretType.starterFieldName(title: title)
    }

    private mutating func renameStarterField(from oldName: String) {
        guard fields.count == 1, fields[0].name == oldName else { return }
        fields[0].name = starterFieldName
    }

    mutating func moveField(id: UUID, by offset: Int) {
        guard let index = fields.firstIndex(where: { $0.id == id }),
              fields.indices.contains(index + offset)
        else { return }
        fields.swapAt(index, index + offset)
    }

    mutating func moveField(id: UUID, to destination: Int) {
        guard let index = fields.firstIndex(where: { $0.id == id }), fields.indices.contains(destination)
        else { return }
        fields.insert(fields.remove(at: index), at: destination)
    }

    static func dropIndex(moving index: Int, by translation: CGFloat, heights: [CGFloat], spacing: CGFloat) -> Int {
        guard heights.indices.contains(index) else { return index }
        var top: CGFloat = 0
        let centers = heights.map { height in
            defer { top += height + spacing }
            return top + height / 2
        }
        let center = centers[index] + translation
        return centers.indices.filter { $0 != index && centers[$0] < center }.count
    }

    func isDirty(against secret: Secret?) -> Bool {
        guard let secret else { return false }
        return title != secret.title
            || space != secret.space
            || folder != secret.folder
            || environment != secret.environment
            || secretType != secret.secretType
            || notes != secret.notes
            || url != secret.url
            || expiresAt != secret.expiresAt
            || fields.map(\.secretField) != secret.fields
    }

    func toSecretDraft(id: String?) -> SecretDraft {
        SecretDraft(
            id: id,
            title: title,
            space: space,
            folder: folder,
            environment: environment,
            secretType: secretType,
            fields: fields.map(\.secretField),
            notes: notes,
            url: url,
            expiresAt: expiresAt
        )
    }

    static func textForCopy(type: SecretType, fields: [EditorField]) -> String {
        type.usesTextEditor ? bodyText(of: fields) : EnvFormat.encode(fields)
    }

    private static func bodyText(of fields: [EditorField]) -> String {
        fields.count == 1 ? fields[0].value : EnvFormat.encode(fields)
    }

    var body: String {
        get {
            Self.bodyText(of: fields)
        }
        set {
            if fields.count == 1 {
                fields[0].value = newValue
            } else {
                fields = [EditorField(name: secretType.starterFieldName, value: newValue, hidden: bodyHidden)]
            }
        }
    }

    var bodyHidden: Bool {
        get {
            fields.isEmpty || fields.contains(where: \.hidden)
        }
        set {
            if fields.isEmpty {
                fields = [EditorField(name: secretType.starterFieldName, value: "", hidden: newValue)]
            } else {
                for index in fields.indices {
                    fields[index].hidden = newValue
                }
            }
        }
    }

    mutating func applyPastedText(_ text: String) {
        let filled = fields.filter { !$0.trimmedName.isEmpty || !$0.value.isEmpty }
        let isOnlyValueUnchanged = filled.count == 1 && filled[0].value == text
        if secretType.usesTextEditor {
            body = text
        } else if isOnlyValueUnchanged {
            return
        } else if let pasted = EnvFormat.parseStrict(text) {
            fields = Self.merging(pasted, into: fields)
        } else if fields.count == 1 {
            fields[0].value = text
        } else {
            fields.append(EditorField(name: SecretType.secureItem.starterFieldName, value: text, hidden: true))
        }
    }

    mutating func mergePastedEnvLines(_ text: String) -> Bool {
        let isMultiLine = text.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline)
        guard !secretType.usesTextEditor, isMultiLine, let pasted = EnvFormat.parseStrict(text) else {
            return false
        }
        fields = Self.merging(pasted, into: fields)
        return true
    }

    private static func merging(_ pasted: [EditorField], into existing: [EditorField]) -> [EditorField] {
        var unmatched = existing.filter { !$0.trimmedName.isEmpty }
        var matched = [EditorField?](repeating: nil, count: pasted.count)
        if unmatched.map(\.exportedName) == pasted.map(\.name) {
            matched = unmatched
            unmatched = []
        }
        for name in [\EditorField.trimmedName, \EditorField.exportedName] {
            for (index, row) in pasted.enumerated() where matched[index] == nil {
                if let found = unmatched.firstIndex(where: { $0[keyPath: name] == row.name }) {
                    matched[index] = unmatched.remove(at: found)
                }
            }
        }
        let merged = zip(pasted, matched).map { row, match -> EditorField in
            guard var field = match else { return row }
            field.value = row.value
            return field
        }
        let unnamedWithValue = existing.filter { $0.trimmedName.isEmpty && !$0.value.isEmpty }
        return merged + unmatched.filter { !$0.value.isEmpty } + unnamedWithValue
    }
}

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
        } else {
            guard let field = fields.primary else { return nil }
            label = field.displayName
            value = field.value
            fieldId = field.id
        }
    }
}

extension Draft {
    var primaryCopy: PrimaryCopy? {
        PrimaryCopy(type: secretType, fields: fields)
    }
}

extension Secret {
    func makeDraft(
        id: String?,
        title: String? = nil,
        space: String? = nil,
        folder: String? = nil,
        fields: [SecretField]? = nil
    ) -> SecretDraft {
        SecretDraft(
            id: id,
            title: title ?? self.title,
            space: space ?? self.space,
            folder: folder ?? self.folder,
            environment: environment,
            secretType: secretType,
            fields: fields ?? self.fields,
            notes: notes,
            url: url,
            expiresAt: expiresAt
        )
    }

    var editorFields: [EditorField] {
        fields.map { EditorField($0) }
    }

    var isTrashed: Bool {
        deletedAt != nil
    }

    var isArchived: Bool {
        archivedAt != nil
    }

    var primaryCopy: PrimaryCopy? {
        PrimaryCopy(type: secretType, fields: editorFields)
    }
}
