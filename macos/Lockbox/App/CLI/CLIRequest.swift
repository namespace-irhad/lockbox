import Foundation

struct CLIReply {
    let body: [String: Any]
    var titles: [String] = []
}

struct CLIRequest {
    let command: CLICommand
    let project: CLIProject?
    private let isLegacy: Bool
    private let body: [String: Any]

    init(_ line: Data) throws {
        guard let body = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let name = body["cmd"] as? String
        else {
            throw CLIFailure.badRequest
        }
        let isCurrent = name.hasSuffix(CLICommand.protocolSuffix)
        guard let command = CLICommand(
            rawValue: isCurrent ? String(name.dropLast(CLICommand.protocolSuffix.count)) : name
        ),
            body["space"] == nil || (isCurrent && body["space"] is String),
            body["program"] == nil || body["program"] is String,
            body["reason"] == nil || (body["reason"] as? String)?.count ?? .max <= CLIRequestSummary.reasonLimit
        else {
            throw CLIFailure.badRequest
        }
        self.command = command
        isLegacy = !isCurrent
        self.body = body
        if command == .run, let references = body["references"] {
            project = try CLIProject(
                file: body["project"],
                references: references,
                environment: body["environment"] as? String,
                space: body["space"] as? String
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
            try vault.trashSecretIfUnchanged(id: secret.id, expectedUpdatedAt: secret.updatedAt)
            return Self.changed(secret.title)
        }
    }

    private static func changed(_ title: String) -> CLIReply {
        CLIReply(body: ["value": title], titles: [title])
    }

    func string(_ key: String) -> String? {
        body[key] as? String
    }

    private func resolve(in vault: Vault, exactOnly: Bool = false) throws -> Secret {
        guard let query = string("query") else { throw CLIFailure.badRequest }
        return try fetch(Self.match(query, among: candidates(in: vault), exactOnly: exactOnly), from: vault)
    }

    private func requestedEnvironment() throws -> Environment? {
        try string("environment").map(Self.environment(named:))
    }

    private func candidates(in vault: Vault) throws -> [[SecretSummary]] {
        let isInScope = try scope()
        let summaries = try vault.listSecrets().filter { isInScope($0.space, $0.environment) }
        guard let environment = try requestedEnvironment(), environment != Environment.none else {
            return [summaries]
        }
        return [
            summaries.filter { $0.environment == environment },
            summaries.filter { $0.environment == Environment.none },
        ]
    }

    private func scope() throws -> (String, Environment) -> Bool {
        let environment = try requestedEnvironment()
        let space = string("space")
        return { secretSpace, secretEnvironment in
            (environment == nil || secretEnvironment == environment || secretEnvironment == Environment.none)
                && (space.map { LibraryNames.same(secretSpace, $0) } ?? true)
        }
    }

    private static func match(
        _ title: String,
        among groups: [[SecretSummary]],
        exactOnly: Bool
    ) throws -> SecretSummary {
        let query = title.lowercased()
        let exact: (SecretSummary) -> Bool = { $0.title.lowercased() == query }
        let partial: (SecretSummary) -> Bool = { $0.title.lowercased().contains(query) }
        let tests = exactOnly ? [exact] : [exact, partial]
        for test in tests {
            for summaries in groups {
                let matches = summaries.filter(test)
                switch matches.count {
                case 0: continue
                case 1: return matches[0]
                default: throw CLIFailure.ambiguous(matches)
                }
            }
        }
        throw CLIFailure.notFound
    }

    private func fetch(_ summary: SecretSummary, from vault: Vault) throws -> Secret {
        let secret = try vault.getSecret(id: summary.id)
        guard secret.updatedAt == summary.updatedAt,
              secret.title == summary.title,
              try scope()(secret.space, secret.environment),
              secret.deletedAt == nil,
              secret.archivedAt == nil
        else { throw CLIFailure.changed }
        return secret
    }

    private static func listing(_ summary: SecretSummary) -> [String: String] {
        [
            "title": summary.title,
            "type": summary.secretType.cliName,
            "space": summary.space,
            "folder": summary.folder,
            "environment": summary.environment.cliName,
        ]
    }

    private static func index(ofFieldNamed name: String, in fields: [EditorField]) throws -> Int? {
        let exact = fields.indices.filter { fields[$0].name == name }
        let wanted = name.lowercased()
        let matches = exact.isEmpty ? fields.indices.filter { fields[$0].name.lowercased() == wanted } : exact
        guard matches.count < 2 else { throw CLIFailure.ambiguousField }
        return matches.first
    }

    private static func field(named name: String, in secret: Secret) throws -> EditorField? {
        let fields = exportedFields(of: secret)
        return try index(ofFieldNamed: name, in: fields).map { fields[$0] }
    }

    private func value(of secret: Secret) throws -> String {
        guard let name = string("field") else {
            guard let field = secret.editorFields.primary else { throw CLIFailure.empty }
            return field.value
        }
        guard let field = try Self.field(named: name, in: secret) else { throw CLIFailure.noField }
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
            return try exported(variables, titles: [secret.title])
        }
        var variables: [[String: String]] = []
        var titles: [String] = []
        var unresolved: [UnresolvedReference] = []
        let tiers = try candidates(in: vault)
        var fetched: [String: Secret] = [:]
        for reference in project.references {
            do {
                let summary = try Self.match(reference.title, among: tiers, exactOnly: true)
                let secret = try fetched[summary.id] ?? fetch(summary, from: vault)
                fetched[summary.id] = secret
                let field: EditorField?
                do {
                    field = try Self.field(named: reference.field, in: secret)
                } catch CLIFailure.ambiguousField {
                    unresolved.append(Self.unresolved(reference, .ambiguousField, title: secret.title))
                    continue
                }
                guard let field else {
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
            throw CLIFailure.unresolved(unresolved, environment: string("environment"), space: string("space"))
        }
        return try exported(variables, titles: titles)
    }

    private func exported(_ variables: [[String: String]], titles: [String]) throws -> CLIReply {
        let names = variables.compactMap { $0["name"]?.lowercased() }
        guard !isLegacy || Set(names).count == names.count else { throw CLIFailure.duplicateVariable }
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
        let environment = try requestedEnvironment() ?? Environment.none
        let field = SecretField(name: type.starterFieldName, value: string("content") ?? "", hidden: true)
        return SecretDraft(
            id: nil,
            title: title,
            space: string("space") ?? "",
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
        for _ in 1...2 {
            do {
                return try setField(name, to: value, in: vault)
            } catch VaultError.Conflict {
                continue
            }
        }
        throw CLIFailure.changed
    }

    private func setField(_ name: String, to value: String, in vault: Vault) throws -> String {
        let secret = try resolve(in: vault, exactOnly: true)
        var fields = secret.editorFields
        if secret.secretType == .envFile {
            guard !isLegacy else { throw CLIFailure.envFileNeedsNewerTool }
            guard EnvFormat.isValidKey(name) else { throw CLIFailure.invalidVariable }
            guard fields.count == 1 else { throw CLIFailure.unreadableEnvFile }
            do {
                fields[0].value = try EnvFormat.setting(name, to: value, in: fields[0].value)
            } catch EnvFormat.UpdateError.duplicateKey {
                throw CLIFailure.duplicateVariable
            } catch EnvFormat.UpdateError.unsupportedValue {
                throw CLIFailure.unsupportedValue
            } catch {
                throw CLIFailure.unreadableEnvFile
            }
        } else if let index = try Self.index(ofFieldNamed: name, in: fields) {
            fields[index].value = value
        } else {
            fields.append(EditorField(name: name, value: value, hidden: true))
        }
        _ = try vault.saveSecretIfUnchanged(
            draft: secret.makeDraft(id: secret.id, fields: fields.map(\.secretField)),
            expectedUpdatedAt: secret.updatedAt
        )
        return secret.title
    }
}
