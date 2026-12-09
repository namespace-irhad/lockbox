import Foundation

struct CLIReply {
    let body: [String: Any]
    var titles: [String] = []
}

struct CLIRequest {
    let command: CLICommand
    let project: CLIProject?
    private let body: [String: Any]

    init(_ line: Data) throws {
        guard let body = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let command = (body["cmd"] as? String).flatMap(CLICommand.init(rawValue:))
        else {
            throw CLIFailure.badRequest
        }
        self.command = command
        self.body = body
        if command == .run, let references = body["references"] {
            project = try CLIProject(
                file: body["project"],
                references: references,
                environment: body["environment"] as? String
            )
        } else {
            project = nil
        }
    }

    func run(on vault: Vault) throws -> CLIReply {
        switch command {
        case .list:
            return CLIReply(body: ["secrets": try vault.listSecrets().map(Self.listing)])
        case .get:
            let secret = try resolve(in: vault)
            return CLIReply(body: ["value": try value(of: secret)], titles: [secret.title])
        case .run:
            return try variables(in: vault)
        case .fields:
            let secret = try resolve(in: vault)
            return CLIReply(body: ["fields": Self.fieldNames(of: secret)], titles: [secret.title])
        case .totp:
            let secret = try resolve(in: vault)
            return CLIReply(body: ["value": try Self.oneTimeCode(of: secret)], titles: [secret.title])
        case .create:
            return Self.changed(try vault.saveSecret(draft: newSecret()).title)
        case .set:
            return Self.changed(try setField(in: vault))
        case .trash:
            let secret = try resolve(in: vault, exactOnly: true)
            try vault.trashSecret(id: secret.id)
            return Self.changed(secret.title)
        }
    }

    private static func changed(_ title: String) -> CLIReply {
        CLIReply(body: ["value": title], titles: [title])
    }

    private func string(_ key: String) -> String? {
        body[key] as? String
    }

    private func resolve(in vault: Vault, exactOnly: Bool = false) throws -> Secret {
        guard let query = string("query") else { throw CLIFailure.badRequest }
        return try resolve(query, in: vault, exactOnly: exactOnly)
    }

    private func resolve(_ title: String, in vault: Vault, exactOnly: Bool) throws -> Secret {
        let query = title.lowercased()
        let environment = try string("environment").map(Self.environment(named:))
        let summaries = try vault.listSecrets().filter { environment == nil || $0.environment == environment }
        var matches = summaries.filter { $0.title.lowercased() == query }
        if matches.isEmpty, !exactOnly {
            matches = summaries.filter { $0.title.lowercased().contains(query) }
        }
        switch matches.count {
        case 0: throw CLIFailure.notFound
        case 1: return try vault.getSecret(id: matches[0].id)
        default: throw CLIFailure.ambiguous(matches)
        }
    }

    private static func listing(_ summary: SecretSummary) -> [String: String] {
        [
            "title": summary.title,
            "type": summary.secretType.cliName,
            "folder": summary.folder,
            "environment": summary.environment.cliName,
        ]
    }

    private static func index(ofFieldNamed name: String, in fields: [EditorField]) -> Int? {
        let wanted = name.lowercased()
        return fields.firstIndex { $0.name.lowercased() == wanted }
    }

    private static func field(named name: String, in secret: Secret) -> EditorField? {
        let fields = exportedFields(of: secret)
        return index(ofFieldNamed: name, in: fields).map { fields[$0] }
    }

    private func value(of secret: Secret) throws -> String {
        guard let name = string("field") else {
            guard let field = secret.editorFields.primary else { throw CLIFailure.empty }
            return field.value
        }
        guard let field = Self.field(named: name, in: secret) else { throw CLIFailure.noField }
        return field.value
    }

    private static func exportedFields(of secret: Secret) -> [EditorField] {
        var fields = secret.editorFields
        if secret.secretType == .envFile, fields.count == 1,
           let parsed = EnvFormat.parseStrict(fields[0].value)
        {
            fields = parsed
        }
        return fields.filter { !$0.trimmedName.isEmpty }
    }

    private static func fieldNames(of secret: Secret) -> [[String: String]] {
        exportedFields(of: secret).map { ["name": $0.name, "variable": EnvFormat.sanitizeKey($0.name)] }
    }

    private func variables(in vault: Vault) throws -> CLIReply {
        guard let project else {
            let secret = try resolve(in: vault)
            let variables = Self.exportedFields(of: secret)
                .map { ["name": EnvFormat.sanitizeKey($0.name), "value": $0.value] }
            return CLIReply(body: ["variables": variables], titles: [secret.title])
        }
        var variables: [[String: String]] = []
        var titles: [String] = []
        var unresolved: [UnresolvedReference] = []
        for reference in project.references {
            do {
                let secret = try resolve(reference.title, in: vault, exactOnly: true)
                guard let field = Self.field(named: reference.field, in: secret) else {
                    unresolved.append(Self.unresolved(reference, .noField, title: secret.title))
                    continue
                }
                variables.append(["name": reference.name, "value": field.value])
                if !titles.contains(secret.title) {
                    titles.append(secret.title)
                }
            } catch CLIFailure.notFound {
                unresolved.append(Self.unresolved(reference, .notFound, title: reference.title))
            } catch CLIFailure.ambiguous {
                unresolved.append(Self.unresolved(reference, .ambiguous, title: reference.title))
            }
        }
        guard unresolved.isEmpty else {
            throw CLIFailure.unresolved(unresolved, environment: string("environment"))
        }
        return CLIReply(body: ["variables": variables], titles: titles)
    }

    private static func unresolved(
        _ reference: CLIProject.Reference,
        _ reason: UnresolvedReference.Reason,
        title: String
    ) -> UnresolvedReference {
        UnresolvedReference(name: reference.name, reason: reason, title: title, field: reference.field)
    }

    private static func oneTimeCode(of secret: Secret) throws -> String {
        guard let config = secret.editorFields.lazy.compactMap(\.totpConfig).first else {
            throw CLIFailure.noOneTimeCode
        }
        return TOTP.code(config)
    }

    private func newSecret() throws -> SecretDraft {
        guard let title = string("title") else { throw CLIFailure.badRequest }
        let type = try string("type").map(Self.secretType(named:)) ?? .secureItem
        let environment = try string("environment").map(Self.environment(named:)) ?? .development
        let field = SecretField(name: type.starterFieldName, value: string("content") ?? "", hidden: true)
        return SecretDraft(
            id: nil,
            title: title,
            folder: string("folder") ?? "",
            environment: environment,
            secretType: type,
            fields: [field],
            notes: "",
            url: "",
            expiresAt: nil
        )
    }

    private static func secretType(named name: String) throws -> SecretType {
        guard let type = SecretType(cliName: name) else { throw CLIFailure.unknownType }
        return type
    }

    private static func environment(named name: String) throws -> Environment {
        guard let environment = Environment(cliName: name) else { throw CLIFailure.unknownEnvironment }
        return environment
    }

    private func setField(in vault: Vault) throws -> String {
        guard let name = string("field"), !name.isEmpty, let value = string("value") else {
            throw CLIFailure.badRequest
        }
        let secret = try resolve(in: vault, exactOnly: true)
        var fields = secret.editorFields
        if let index = Self.index(ofFieldNamed: name, in: fields) {
            fields[index].value = value
        } else {
            fields.append(EditorField(name: name, value: value, hidden: true))
        }
        _ = try vault.saveSecret(
            draft: secret.makeDraft(id: secret.id, fields: fields.map(\.secretField))
        )
        return secret.title
    }
}
