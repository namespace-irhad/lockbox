import Foundation
import Testing

@Suite(.serialized) final class CLIRequestTests {
    private let directory: URL
    private let vault: Vault

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lockbox-cli-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        vault = try Vault.open(path: directory.appendingPathComponent("vault.db").path)
        try vault.create(password: "correct horse battery staple")
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func reply(_ body: [String: Any]) throws -> CLIReply {
        try request(body).run(on: vault)
    }

    private func request(_ body: [String: Any]) throws -> CLIRequest {
        var wire = body
        if let command = body["cmd"] as? String {
            wire["cmd"] = command + CLICommand.protocolSuffix
        }
        return try CLIRequest(JSONSerialization.data(withJSONObject: wire))
    }

    private func run(_ body: [String: Any]) throws -> [String: Any] {
        try reply(body).body
    }

    private func create(_ title: String, type: String = "api-key", content: String = "value") throws {
        _ = try run(["cmd": "create", "title": title, "type": type, "content": content])
    }

    private func value(_ body: [String: String]) throws -> String? {
        try run(body)["value"] as? String
    }

    private func body(of title: String) throws -> String? {
        let id = try #require(try vault.listSecrets().first { $0.title == title }?.id)
        return try vault.getSecret(id: id).fields.first?.value
    }

    private func failure(_ body: [String: Any]) -> String? {
        do {
            _ = try run(body)
            return nil
        } catch {
            return (error as? CLIFailure)?.code
        }
    }

    private func project(_ references: [[String: String]], environment: String? = nil) -> [String: Any] {
        var body: [String: Any] = ["cmd": "run", "project": "/Users/me/app/.lockbox", "references": references]
        body["environment"] = environment
        return body
    }

    @Test func rejectsUnknownCommandsAndBrokenJSON() {
        #expect(throws: CLIFailure.self) { try CLIRequest(Data("not json".utf8)) }
        #expect(throws: CLIFailure.self) { try CLIRequest(Data(#"{"cmd":"purge"}"#.utf8)) }
    }

    @Test func currentRequestsCarryTheProtocolSuffixAndOnlyTheyMayNameASpace() {
        #expect(throws: CLIFailure.self) {
            try CLIRequest(Data(#"{"cmd":"get","query":"x","space":"Work"}"#.utf8))
        }
        #expect(throws: CLIFailure.self) {
            try CLIRequest(Data(#"{"cmd":"get-v2","query":"x","space":7}"#.utf8))
        }
        #expect(throws: CLIFailure.self) { try CLIRequest(Data(#"{"cmd":"purge-v2","query":"x"}"#.utf8)) }
        #expect((try? CLIRequest(Data(#"{"cmd":"trash-v2","query":"x","space":"Work"}"#.utf8)))?.command == .trash)
        #expect((try? CLIRequest(Data(#"{"cmd":"set-v2","query":"x"}"#.utf8)))?.command == .set)
        #expect((try? CLIRequest(Data(#"{"cmd":"set","query":"x"}"#.utf8)))?.command == .set)
        #expect(CLIFailure.badRequest.response["protocol"] as? Int == CLICommand.protocolVersion)
    }

    @Test func anOlderToolKeepsWorkingButCannotSetEnvFileVariables() throws {
        try create("app env", type: "env-file", content: "TOKEN=old\nOTHER=keep")
        try create("plain", content: "original")
        let legacy = { (body: String) in try CLIRequest(Data(body.utf8)).run(on: self.vault).body }
        #expect(try legacy(#"{"cmd":"get","query":"app env","field":"TOKEN"}"#)["value"] as? String == "old")
        _ = try legacy(#"{"cmd":"set","query":"plain","field":"key","value":"rotated"}"#)
        #expect(try value(["cmd": "get", "query": "plain"]) == "rotated")
        let refused = #expect(throws: CLIFailure.self) {
            _ = try legacy(#"{"cmd":"set","query":"app env","field":"content","value":"TOKEN=new"}"#)
        }
        #expect(refused?.code == "update-the-lockbox-tool-to-set-env-file-variables")
        #expect(try body(of: "app env") == "TOKEN=old\nOTHER=keep")
    }

    @Test func onlyCreateSetAndTrashChangeTheVault() {
        let changing = ["create", "set", "trash"]
        for name in ["list", "get", "run", "fields", "totp", "create", "set", "trash"] {
            #expect(CLICommand(rawValue: name)?.changesVault == changing.contains(name))
        }
    }

    @Test func createUsesDefaultsAndStoresStdinAsTheStarterField() throws {
        _ = try run(["cmd": "create", "title": "Plain", "content": "hunter2"])
        let listed = try run(["cmd": "list"])["secrets"] as? [[String: String]]
        #expect(listed == [[
            "title": "Plain",
            "type": "secure-item",
            "space": VaultLimits.defaultSpace,
            "folder": VaultLimits.defaultFolder,
            "environment": "none",
        ]])
        _ = try run(["cmd": "create", "title": "Deploy", "space": "Work"])
        let work = try run(["cmd": "list"])["secrets"] as? [[String: String]]
        #expect(work?.first { $0["title"] == "Deploy" }?["space"] == "Work")
        #expect(try value(["cmd": "get", "query": "Plain", "field": "SECRET"]) == "hunter2")
        #expect(failure(["cmd": "create", "title": "Bad", "type": "nope"]) == "unknown-type")
        #expect(failure(["cmd": "create", "title": "Bad", "environment": "nope"]) == "unknown-environment")
    }

    @Test func everyFailureAnswersWithItsCodeAndOnlyDataNextToIt() {
        #expect(CLIFailure.notFound.response as NSDictionary == ["ok": false, "error": "not-found", "protocol": 2])
        #expect(CLIFailure.failed(reason: nil).response as NSDictionary == [
            "ok": false, "error": "failed", "protocol": 2,
        ])
        #expect(CLIFailure.failed(reason: "secret title cannot be empty").response as NSDictionary == [
            "ok": false, "error": "failed", "protocol": 2, "reason": "secret title cannot be empty",
        ])
        #expect(CLIFailure.unknownType.response as NSDictionary == [
            "ok": false,
            "error": "unknown-type",
            "protocol": 2,
            "allowed": ["api-key", "token", "ssh-key", "env-file", "secure-item"],
        ])
        #expect(CLIFailure.unknownEnvironment.response as NSDictionary == [
            "ok": false, "error": "unknown-environment", "protocol": 2, "allowed": ["none", "dev", "staging", "prod"],
        ])
    }

    @Test func getMatchesExactTitleFirstThenSubstring() throws {
        try create("prod", content: "one")
        try create("prod-db", content: "two")
        try create("staging-db", content: "three")
        #expect(try value(["cmd": "get", "query": "PROD"]) == "one")
        #expect(try value(["cmd": "get", "query": "staging"]) == "three")
        #expect(failure(["cmd": "get", "query": "db"]) == "ambiguous")
        #expect(failure(["cmd": "get", "query": "missing"]) == "not-found")
        #expect(failure(["cmd": "get", "query": "prod", "field": "nope"]) == "no-field")
    }

    @Test func environmentPicksBetweenSecretsWithTheSameTitle() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "prod", "content": "live key"])

        let ambiguous = #expect(throws: CLIFailure.self) { try self.run(["cmd": "get", "query": "stripe"]) }
        let candidates = ambiguous?.response["candidates"] as? [[String: String]]
        #expect(candidates.map(Set.init) == [
            ["title": "Stripe", "space": VaultLimits.defaultSpace, "environment": "dev"],
            ["title": "Stripe", "space": VaultLimits.defaultSpace, "environment": "prod"],
        ])

        #expect(try value(["cmd": "get", "query": "stripe", "environment": "prod"]) == "live key")
        #expect(try value(["cmd": "get", "query": "str", "environment": "dev"]) == "test key")
        #expect(failure(["cmd": "get", "query": "stripe", "environment": "staging"]) == "not-found")
        #expect(failure(["cmd": "get", "query": "stripe", "environment": "nope"]) == "unknown-environment")

        let variables = try run(["cmd": "run", "query": "stripe", "environment": "prod"])["variables"]
        #expect(variables as? [[String: String]] == [["name": "SECRET", "value": "live key"]])

        #expect(failure(["cmd": "set", "query": "stripe", "field": "secret", "value": "x"]) == "ambiguous")
        _ = try run(["cmd": "set", "query": "stripe", "environment": "dev", "field": "secret", "value": "rotated"])
        #expect(try value(["cmd": "get", "query": "stripe", "environment": "dev"]) == "rotated")
        #expect(try value(["cmd": "get", "query": "stripe", "environment": "prod"]) == "live key")

        #expect(failure(["cmd": "trash", "query": "stripe"]) == "ambiguous")
        _ = try run(["cmd": "trash", "query": "stripe", "environment": "dev"])
        #expect(try value(["cmd": "get", "query": "stripe"]) == "live key")
    }

    @Test func secretsWithoutAnEnvironmentAreTheFallbackForEveryEnvironment() throws {
        _ = try run(["cmd": "create", "title": "GitHub", "content": "shared token"])
        _ = try run(["cmd": "create", "title": "Stripe", "content": "shared key"])
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])

        for environment in ["dev", "staging", "prod", "none"] {
            #expect(try value(["cmd": "get", "query": "github", "environment": environment]) == "shared token")
            #expect(try value(["cmd": "get", "query": "git", "environment": environment]) == "shared token")
        }
        #expect(try value(["cmd": "get", "query": "stripe", "environment": "dev"]) == "test key")
        #expect(try value(["cmd": "get", "query": "stripe", "environment": "prod"]) == "shared key")
        #expect(try value(["cmd": "get", "query": "stripe", "environment": "none"]) == "shared key")
        #expect(failure(["cmd": "get", "query": "stripe"]) == "ambiguous")

        let variables = try run(["cmd": "run", "query": "github", "environment": "prod"])["variables"]
        #expect(variables as? [[String: String]] == [["name": "SECRET", "value": "shared token"]])
        _ = try run(["cmd": "set", "query": "github", "environment": "staging", "field": "secret", "value": "rotated"])
        #expect(try value(["cmd": "get", "query": "github"]) == "rotated")
        _ = try run(["cmd": "trash", "query": "stripe", "environment": "prod"])
        #expect(try value(["cmd": "get", "query": "stripe"]) == "test key")
        #expect(failure(["cmd": "get", "query": "stripe", "environment": "none"]) == "not-found")
    }

    @Test func anExactTitleWithoutAnEnvironmentBeatsAPartialOneInTheEnvironment() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])
        _ = try run(["cmd": "create", "title": "str", "content": "shared"])
        #expect(try value(["cmd": "get", "query": "str", "environment": "dev"]) == "shared")
        #expect(try value(["cmd": "get", "query": "stri", "environment": "dev"]) == "test key")
    }

    @Test func noneLooksOnlyAtSecretsWithoutAnEnvironment() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "prod", "content": "live key"])
        #expect(failure(["cmd": "get", "query": "stripe", "environment": "none"]) == "not-found")
        #expect(try value(["cmd": "get", "query": "stripe"]) == "live key")
    }

    @Test func severalSecretsWithoutAnEnvironmentAreAmbiguousInTheFallback() throws {
        _ = try run(["cmd": "create", "title": "GitHub", "space": "Work", "content": "work token"])
        _ = try run(["cmd": "create", "title": "GitHub", "content": "home token"])
        let ambiguous = #expect(throws: CLIFailure.self) {
            try self.run(["cmd": "get", "query": "github", "environment": "dev"])
        }
        let candidates = ambiguous?.response["candidates"] as? [[String: String]]
        #expect(candidates.map(Set.init) == [
            ["title": "GitHub", "space": "Work", "environment": "none"],
            ["title": "GitHub", "space": VaultLimits.defaultSpace, "environment": "none"],
        ])
        #expect(try value(["cmd": "get", "query": "github", "environment": "dev", "space": "Work"]) == "work token")
    }

    @Test func projectLinesFallBackToSecretsWithoutAnEnvironmentOneByOne() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])
        _ = try run(["cmd": "create", "title": "Stripe", "content": "shared key"])
        _ = try run(["cmd": "create", "title": "GitHub", "content": "shared token"])
        let references = [
            ["name": "STRIPE_KEY", "title": "stripe", "field": "secret"],
            ["name": "GITHUB_TOKEN", "title": "github", "field": "secret"],
        ]

        #expect(try run(project(references, environment: "dev"))["variables"] as? [[String: String]] == [
            ["name": "STRIPE_KEY", "value": "test key"],
            ["name": "GITHUB_TOKEN", "value": "shared token"],
        ])
        #expect(try run(project(references, environment: "prod"))["variables"] as? [[String: String]] == [
            ["name": "STRIPE_KEY", "value": "shared key"],
            ["name": "GITHUB_TOKEN", "value": "shared token"],
        ])
        #expect(try run(project(references, environment: "none"))["variables"] as? [[String: String]] == [
            ["name": "STRIPE_KEY", "value": "shared key"],
            ["name": "GITHUB_TOKEN", "value": "shared token"],
        ])
    }

    @Test func setAndTrashNeedTheExactTitle() throws {
        try create("prod-db", content: "original")
        #expect(failure(["cmd": "set", "query": "prod", "field": "key", "value": "x"]) == "not-found")
        #expect(failure(["cmd": "trash", "query": "prod"]) == "not-found")
        #expect(try value(["cmd": "get", "query": "prod-db"]) == "original")

        #expect(try value(["cmd": "set", "query": "Prod-DB", "field": "KEY", "value": "changed"]) == "prod-db")
        #expect(try value(["cmd": "get", "query": "prod-db"]) == "changed")
        _ = try run(["cmd": "set", "query": "prod-db", "field": "region", "value": "eu"])
        #expect(try value(["cmd": "get", "query": "prod-db", "field": "region"]) == "eu")

        #expect(try value(["cmd": "trash", "query": "prod-db"]) == "prod-db")
        #expect(failure(["cmd": "get", "query": "prod-db"]) == "not-found")
    }

    @Test func setKeepsRotatingPastTheVersionCapWithoutLosingTheOriginal() throws {
        try create("rotating", content: "original")
        let id = try #require(try vault.listSecrets().first?.id)
        let rounds = 2 * VaultLimits.versionCap
        for round in 1...rounds {
            _ = try run(["cmd": "set", "query": "rotating", "field": "key", "value": "v\(round)"])
        }

        let history = try vault.listVersions(id: id)
        #expect(history.count == VaultLimits.versionCap)
        #expect(history.first?.fields.first?.value == "v\(rounds - 1)")
        #expect(history.last?.fields.first?.value == "original")
        #expect(try value(["cmd": "get", "query": "rotating"]) == "v\(rounds)")
    }

    @Test func fieldsBecomeEnvironmentVariableNames() throws {
        try create("api", content: "abc")
        _ = try run(["cmd": "set", "query": "api", "field": "signing secret", "value": "xyz"])
        let variables = try run(["cmd": "run", "query": "api"])["variables"] as? [[String: String]]
        #expect(variables == [
            ["name": "KEY", "value": "abc"],
            ["name": "SIGNING_SECRET", "value": "xyz"],
        ])
    }

    @Test func fieldsListsNamesAndVariablesWithoutValues() throws {
        try create("api", content: "abc")
        _ = try run(["cmd": "set", "query": "api", "field": "signing secret", "value": "xyz"])
        let listed = try reply(["cmd": "fields", "query": "api"])
        #expect(listed.body["fields"] as? [[String: String]] == [
            ["name": "key", "variable": "KEY"],
            ["name": "signing secret", "variable": "SIGNING_SECRET"],
        ])
        #expect(listed.titles == ["api"])
    }

    @Test func envFileIsParsedIntoItsVariables() throws {
        try create("app env", type: "env-file", content: "# local\nexport API_KEY=abc\nDB_URL=\"postgres://u:p@h/db\"")
        #expect(try value(["cmd": "get", "query": "app env"])?.hasPrefix("# local") == true)
        #expect(try value(["cmd": "get", "query": "app env", "field": "db_url"]) == "postgres://u:p@h/db")
        #expect(failure(["cmd": "get", "query": "app env", "field": "content"]) == "no-field")
        let variables = try run(["cmd": "run", "query": "app env"])["variables"] as? [[String: String]]
        #expect(variables == [
            ["name": "API_KEY", "value": "abc"],
            ["name": "DB_URL", "value": "postgres://u:p@h/db"],
        ])
        let fields = try run(["cmd": "fields", "query": "app env"])["fields"] as? [[String: String]]
        #expect(fields == [
            ["name": "API_KEY", "variable": "API_KEY"],
            ["name": "DB_URL", "variable": "DB_URL"],
        ])
    }

    @Test func setOnAnEnvFileUpdatesItsVariablesInPlace() throws {
        try create("app env", type: "env-file", content: "API_KEY=abc\nDB_URL=\"postgres://u:p@h/db\"")
        _ = try run(["cmd": "set", "query": "app env", "field": "API_KEY", "value": "rotated"])
        _ = try run(["cmd": "set", "query": "app env", "field": "REGION", "value": "eu west"])
        #expect(try value(["cmd": "get", "query": "app env", "field": "API_KEY"]) == "rotated")
        #expect(try value(["cmd": "get", "query": "app env", "field": "region"]) == "eu west")
        #expect(try value(["cmd": "get", "query": "app env", "field": "DB_URL"]) == "postgres://u:p@h/db")
        let fields = try run(["cmd": "fields", "query": "app env"])["fields"] as? [[String: String]]
        #expect(fields?.map { $0["name"] } == ["API_KEY", "DB_URL", "REGION"])
        let variables = try run(["cmd": "run", "query": "app env"])["variables"] as? [[String: String]]
        #expect(variables == [
            ["name": "API_KEY", "value": "rotated"],
            ["name": "DB_URL", "value": "postgres://u:p@h/db"],
            ["name": "REGION", "value": "eu west"],
        ])
        #expect(try vault.getSecret(id: try #require(try vault.listSecrets().first?.id)).fields.count == 1)
    }

    @Test func setOnAnEnvFileMatchesTheKeyExactlyAndKeepsEveryOtherLine() throws {
        try create("app env", type: "env-file", content: "# local\nexport API_KEY=abc\n\nDB_URL=x\n")
        _ = try run(["cmd": "set", "query": "app env", "field": "API_KEY", "value": "rotated"])
        _ = try run(["cmd": "set", "query": "app env", "field": "REGION", "value": "eu"])
        #expect(try body(of: "app env") == "# local\nexport API_KEY=rotated\n\nDB_URL=x\nREGION=eu\n")
        #expect(failure(["cmd": "set", "query": "app env", "field": "api_key", "value": "x"]) == "duplicate-variable")
        #expect(failure(["cmd": "set", "query": "app env", "field": "api-key", "value": "x"]) == "invalid-variable")
        #expect(failure(["cmd": "set", "query": "app env", "field": "1KEY", "value": "x"]) == "invalid-variable")
        #expect(failure(["cmd": "set", "query": "app env", "field": "API_KEY", "value": "a\r\nb"]) == "unsupported-value")
        #expect(try body(of: "app env") == "# local\nexport API_KEY=rotated\n\nDB_URL=x\nREGION=eu\n")

        try create("commented env", type: "env-file", content: "TOKEN=old # rotate monthly")
        #expect(failure(["cmd": "set", "query": "commented env", "field": "TOKEN", "value": "x"]) == "unreadable-env-file")
        #expect(try body(of: "commented env") == "TOKEN=old # rotate monthly")
    }

    @Test func namedReadsPreferTheExactFieldAndRefuseAmbiguousOnes() throws {
        try create("mixed env", type: "env-file", content: "API_KEY=production\napi_key=development\nTOKEN=a\nTOKEN=b")
        #expect(try value(["cmd": "get", "query": "mixed env", "field": "API_KEY"]) == "production")
        #expect(try value(["cmd": "get", "query": "mixed env", "field": "api_key"]) == "development")
        #expect(failure(["cmd": "get", "query": "mixed env", "field": "Api_Key"]) == "ambiguous-field")
        #expect(failure(["cmd": "get", "query": "mixed env", "field": "TOKEN"]) == "ambiguous-field")
        let ambiguous = #expect(throws: CLIFailure.self) {
            try self.run(self.project([
                ["name": "KEY", "title": "mixed env", "field": "Api_Key"],
                ["name": "TOKEN", "title": "mixed env", "field": "TOKEN"],
            ]))
        }
        #expect(ambiguous?.response["references"] as? [[String: String]] == [
            ["name": "KEY", "reason": "ambiguous-field", "title": "mixed env", "field": "Api_Key"],
            ["name": "TOKEN", "reason": "ambiguous-field", "title": "mixed env", "field": "TOKEN"],
        ])
        #expect(failure(["cmd": "set", "query": "mixed env", "field": "TOKEN", "value": "x"]) == "duplicate-variable")

        let legacyRun = #expect(throws: CLIFailure.self) {
            try CLIRequest(Data(#"{"cmd":"run","query":"mixed env"}"#.utf8)).run(on: self.vault)
        }
        #expect(legacyRun?.code == "duplicate-variable")
        #expect((try run(["cmd": "run", "query": "mixed env"])["variables"] as? [[String: String]])?.count == 4)
    }

    @Test func setRefusesEnvFilesItCannotEditSafely() throws {
        for (title, text) in [
            ("empty assignment", "TOKEN="),
            ("padded token", "dGhpc2lzc2VjcmV0dG9rZW4="),
            ("backtick", "CONFIG=`A=1\nTOKEN=inside`"),
            ("open quote", "CONFIG=\"A=1\nTOKEN=inside\""),
        ] {
            try create(title, type: "env-file", content: text)
            #expect(failure(["cmd": "set", "query": title, "field": "REGION", "value": "eu"]) == "unreadable-env-file")
            #expect(failure(["cmd": "set", "query": title, "field": "TOKEN", "value": "x"]) == "unreadable-env-file")
            #expect(try body(of: title) == text)
        }
        let fields = try run(["cmd": "fields", "query": "padded token"])["fields"] as? [[String: String]]
        #expect(fields?.map { $0["name"] } != ["dGhpc2lzc2VjcmV0dG9rZW4"])

        let converted = try vault.saveSecret(draft: SecretDraft(
            id: nil,
            title: "converted",
            space: "",
            folder: "",
            environment: .development,
            secretType: .envFile,
            fields: [
                SecretField(name: "TOKEN", value: "t", hidden: true),
                SecretField(name: "REGION", value: "eu", hidden: true),
            ],
            notes: "",
            url: "",
            expiresAt: nil
        ))
        #expect(failure(["cmd": "set", "query": "converted", "field": "token", "value": "x"]) == "unreadable-env-file")
        let legacy = #expect(throws: CLIFailure.self) {
            try CLIRequest(Data(#"{"cmd":"set","query":"converted","field":"TOKEN","value":"x"}"#.utf8)).run(on: self.vault)
        }
        #expect(legacy?.code == "update-the-lockbox-tool-to-set-env-file-variables")
        #expect(try vault.getSecret(id: converted.id).fields.map(\.value) == ["t", "eu"])
    }

    @Test func setRefusesAnEnvFileItCannotReadAndLeavesItAlone() throws {
        let text = "API_KEY=abc\nthis is not an assignment"
        try create("notes env", type: "env-file", content: text)
        #expect(failure(["cmd": "set", "query": "notes env", "field": "API_KEY", "value": "x"]) == "unreadable-env-file")
        #expect(try body(of: "notes env") == text)

        let padded = "OTHER==padding\nTOKEN=old"
        try create("padded env", type: "env-file", content: padded)
        #expect(failure(["cmd": "set", "query": "padded env", "field": "TOKEN", "value": "x"]) == "unreadable-env-file")
        #expect(try body(of: "padded env") == padded)
        #expect(try vault.listVersions(id: try #require(try vault.listSecrets().first?.id)).isEmpty)
    }

    @Test func aSaveAgainstAStaleReadIsAConflict() throws {
        try create("raced", content: "original")
        let stale = try vault.getSecret(id: try #require(try vault.listSecrets().first?.id))
        _ = try run(["cmd": "set", "query": "raced", "field": "key", "value": "first"])
        #expect(throws: VaultError.Conflict) {
            try self.vault.saveSecretIfUnchanged(
                draft: stale.makeDraft(id: stale.id, title: "second"),
                expectedUpdatedAt: stale.updatedAt
            )
        }
        #expect(try value(["cmd": "get", "query": "raced"]) == "first")
        #expect(throws: VaultError.Conflict) {
            try self.vault.trashSecretIfUnchanged(id: stale.id, expectedUpdatedAt: stale.updatedAt)
        }
        #expect(try value(["cmd": "get", "query": "raced"]) == "first")

        let current = try vault.getSecret(id: stale.id)
        try vault.archiveSecret(id: current.id)
        #expect(throws: VaultError.Conflict) {
            try self.vault.trashSecretIfUnchanged(id: current.id, expectedUpdatedAt: current.updatedAt)
        }
        #expect(throws: VaultError.Conflict) {
            try self.vault.saveSecretIfUnchanged(
                draft: current.makeDraft(id: current.id, title: "third"),
                expectedUpdatedAt: current.updatedAt
            )
        }
        #expect(try vault.listArchived().map(\.title) == ["raced"])
    }

    @Test func setOnAnEmptyEnvFileStartsItsVariables() throws {
        try create("blank env", type: "env-file", content: "")
        _ = try run(["cmd": "set", "query": "blank env", "field": "TOKEN", "value": "t0k3n"])
        let variables = try run(["cmd": "run", "query": "blank env"])["variables"] as? [[String: String]]
        #expect(variables == [["name": "TOKEN", "value": "t0k3n"]])
    }

    @Test func spaceNarrowsEveryLookup() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "space": "Work", "content": "work key"])
        _ = try run(["cmd": "create", "title": "Stripe", "space": "Home", "content": "home key"])
        #expect(failure(["cmd": "get", "query": "stripe"]) == "ambiguous")
        #expect(try value(["cmd": "get", "query": "stripe", "space": "work"]) == "work key")
        #expect(try value(["cmd": "get", "query": "str", "space": "Home"]) == "home key")
        #expect(failure(["cmd": "get", "query": "stripe", "space": "Other"]) == "not-found")

        _ = try run(["cmd": "set", "query": "Stripe", "space": "Home", "field": "SECRET", "value": "new home key"])
        #expect(try value(["cmd": "get", "query": "stripe", "space": "Home"]) == "new home key")
        #expect(try value(["cmd": "get", "query": "stripe", "space": "Work"]) == "work key")
        let fields = try reply(["cmd": "fields", "query": "stripe", "space": "Work"])
        #expect(fields.titles == ["Stripe"])

        var body = project([["name": "STRIPE_KEY", "title": "stripe", "field": "SECRET"]])
        #expect(failure(body) == "unresolved")
        body["space"] = "Work"
        #expect(try run(body)["variables"] as? [[String: String]] == [["name": "STRIPE_KEY", "value": "work key"]])

        _ = try run(["cmd": "trash", "query": "stripe", "space": "Work"])
        #expect(try value(["cmd": "get", "query": "stripe"]) == "new home key")
    }

    @Test func projectReferencesResolveToTheNamedVariables() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "prod", "content": "live key"])
        try create("Postgres", type: "env-file", content: "URL=postgres://db\nPASSWORD=hunter2")
        let references = [
            ["name": "STRIPE_SECRET_KEY", "title": "stripe", "field": "SECRET"],
            ["name": "DATABASE_URL", "title": "Postgres", "field": "url"],
            ["name": "DATABASE_PASSWORD", "title": "Postgres", "field": "password"],
        ]

        let resolved = try reply(project(references, environment: "dev"))
        #expect(resolved.body["variables"] as? [[String: String]] == [
            ["name": "STRIPE_SECRET_KEY", "value": "test key"],
            ["name": "DATABASE_URL", "value": "postgres://db"],
            ["name": "DATABASE_PASSWORD", "value": "hunter2"],
        ])
        #expect(resolved.titles == ["Stripe", "Postgres"])
    }

    @Test func aProjectFileIsApprovedByItsPathAndItsLinesInAnyOrder() throws {
        let lines = [
            ["name": "B", "title": "Postgres", "field": "url"],
            ["name": "A", "title": "Team / API", "field": "key"],
        ]
        let request = try CLIRequest(JSONSerialization.data(withJSONObject: project(lines)))
        let approved = try #require(request.project)
        #expect(approved.directory == "/Users/me/app")
        #expect(approved.lines == ["B = Postgres/url", "A = Team / API/key"])
        #expect(approved.approvalKey == "/Users/me/app/.lockbox\n\n\nA = Team / API/key\nB = Postgres/url")

        let reordered = try CLIProject(file: "/Users/me/app/.lockbox", references: Array(lines.reversed()))
        #expect(reordered.approvalKey == approved.approvalKey)
        let changed = try CLIProject(file: "/Users/me/app/.lockbox", references: [lines[0]])
        #expect(changed.approvalKey != approved.approvalKey)
        let elsewhere = try CLIProject(file: "/tmp/.lockbox", references: lines)
        #expect(elsewhere.approvalKey != approved.approvalKey)
    }

    @Test func approvingAProjectFileForOneEnvironmentOrSpaceDoesNotApproveAnother() throws {
        let lines = [["name": "A", "title": "Stripe", "field": "key"]]
        let scopes: [(String?, String?)] = [(nil, nil), ("dev", nil), ("prod", nil), (nil, "Personal"), (nil, "Work")]
        let projects = try scopes.map { environment, space in
            var body = project(lines, environment: environment)
            body["space"] = space
            return try #require(request(body).project)
        }
        #expect(Set(projects.map(\.approvalKey)).count == scopes.count)
        #expect(projects.map(\.space) == scopes.map(\.1))

        var recased = project(lines)
        recased["space"] = "WORK"
        let sameSpace = try #require(request(recased).project)
        #expect(sameSpace.approvalKey == projects[4].approvalKey)

        #expect(failure(project(lines, environment: "prod\nAllow")) == "bad-request")
        var hostileSpace = project(lines)
        hostileSpace["space"] = "Work\nAllow"
        #expect(failure(hostileSpace) == "bad-request")
    }

    @Test func aProjectFileNeedsAnAbsolutePathAndPlainSingleLineNames() {
        let line = ["name": "A", "title": "Stripe", "field": "key"]
        #expect(failure(["cmd": "run", "references": [line]]) == "bad-request")
        #expect(failure(["cmd": "run", "project": ".lockbox", "references": [line]]) == "bad-request")
        #expect(failure(project([])) == "bad-request")
        #expect(failure(project([["name": "A", "title": "Stripe"]])) == "bad-request")
        for hostile in ["Stripe\nB = AWS/secret", "Stripe\u{1B}[2J", "Stripe\u{202E}", "Stripe\u{2028}", ""] {
            #expect(failure(project([["name": "A", "title": hostile, "field": "key"]])) == "bad-request")
        }
    }

    @Test func unresolvedProjectReferencesAreAllReported() throws {
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "dev", "content": "test key"])
        _ = try run(["cmd": "create", "title": "Stripe", "environment": "prod", "content": "live key"])
        try create("Postgres", content: "postgres://db")
        let references = [
            ["name": "STRIPE_SECRET_KEY", "title": "Stripe", "field": "secret"],
            ["name": "DATABASE_URL", "title": "Postgres", "field": "url"],
            ["name": "REDIS_URL", "title": "Redis", "field": "url"],
            ["name": "PARTIAL", "title": "Post", "field": "key"],
            ["name": "DATABASE_KEY", "title": "Postgres", "field": "key"],
        ]

        let failure = #expect(throws: CLIFailure.self) { try self.run(self.project(references)) }
        #expect(failure?.response["environment"] == nil)
        #expect(failure?.response["references"] as? [[String: String]] == [
            ["name": "STRIPE_SECRET_KEY", "reason": "ambiguous", "title": "Stripe", "field": "secret"],
            ["name": "DATABASE_URL", "reason": "no-field", "title": "Postgres", "field": "url"],
            ["name": "REDIS_URL", "reason": "not-found", "title": "Redis", "field": "url"],
            ["name": "PARTIAL", "reason": "not-found", "title": "Post", "field": "key"],
        ])

        let inStaging = #expect(throws: CLIFailure.self) {
            try self.run(self.project([references[0]], environment: "staging"))
        }
        #expect(inStaging?.response["environment"] as? String == "staging")
        #expect(inStaging?.response["references"] as? [[String: String]] == [
            ["name": "STRIPE_SECRET_KEY", "reason": "not-found", "title": "Stripe", "field": "secret"],
        ])
    }

    @Test func everyCommandButListNamesTheSecretsItTouched() throws {
        try create("login", content: "password")
        _ = try run(["cmd": "set", "query": "login", "field": "totp", "value": "JBSWY3DPEHPK3PXP"])
        #expect(try reply(["cmd": "list"]).titles.isEmpty)
        #expect(try reply(["cmd": "fields", "query": "log"]).titles == ["login"])
        #expect(try reply(["cmd": "get", "query": "log"]).titles == ["login"])
        #expect(try reply(["cmd": "run", "query": "login"]).titles == ["login"])
        #expect(try reply(["cmd": "totp", "query": "login"]).titles == ["login"])
        #expect(try reply(["cmd": "set", "query": "LOGIN", "field": "key", "value": "x"]).titles == ["login"])
        #expect(try reply(["cmd": "create", "title": "fresh"]).titles == ["fresh"])
        #expect(try reply(["cmd": "trash", "query": "fresh"]).titles == ["fresh"])
    }

    @Test func totpNeedsAOneTimeCodeField() throws {
        try create("login", content: "password")
        #expect(failure(["cmd": "totp", "query": "login"]) == "no-totp")
        _ = try run(["cmd": "set", "query": "login", "field": "totp", "value": "JBSWY3DPEHPK3PXP"])
        #expect(try value(["cmd": "totp", "query": "login"])?.count == 6)
    }

    @Test func getWithoutAFieldPrefersTheFirstHiddenValue() throws {
        _ = try vault.saveSecret(draft: SecretDraft(
            id: nil,
            title: "Postgres",
            space: VaultLimits.defaultSpace,
            folder: VaultLimits.defaultFolder,
            environment: .development,
            secretType: .secureItem,
            fields: [
                SecretField(name: "host", value: "db.internal", hidden: false),
                SecretField(name: "password", value: "s3cret", hidden: true),
            ],
            notes: "",
            url: "",
            expiresAt: nil
        ))
        #expect(try value(["cmd": "get", "query": "postgres"]) == "s3cret")
        #expect(try value(["cmd": "get", "query": "postgres", "field": "host"]) == "db.internal")
    }

    @Test func lockedVaultRefusesEverything() throws {
        try create("api")
        vault.lock()
        #expect(throws: VaultError.Locked) { try run(["cmd": "list"]) }
        #expect(throws: VaultError.Locked) { try run(["cmd": "get", "query": "api"]) }
    }
}
