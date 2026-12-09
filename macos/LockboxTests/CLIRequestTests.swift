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
        try CLIRequest(JSONSerialization.data(withJSONObject: body)).run(on: vault)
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
            "folder": VaultLimits.defaultFolder,
            "environment": "dev",
        ]])
        #expect(try value(["cmd": "get", "query": "Plain", "field": "SECRET"]) == "hunter2")
        #expect(failure(["cmd": "create", "title": "Bad", "type": "nope"]) == "unknown-type")
        #expect(failure(["cmd": "create", "title": "Bad", "environment": "nope"]) == "unknown-environment")
    }

    @Test func everyFailureAnswersWithItsCodeAndOnlyDataNextToIt() {
        #expect(CLIFailure.notFound.response as NSDictionary == ["ok": false, "error": "not-found"])
        #expect(CLIFailure.failed(reason: nil).response as NSDictionary == ["ok": false, "error": "failed"])
        #expect(CLIFailure.failed(reason: "secret title cannot be empty").response as NSDictionary == [
            "ok": false, "error": "failed", "reason": "secret title cannot be empty",
        ])
        #expect(CLIFailure.unknownType.response as NSDictionary == [
            "ok": false,
            "error": "unknown-type",
            "allowed": ["api-key", "token", "ssh-key", "env-file", "secure-item"],
        ])
        #expect(CLIFailure.unknownEnvironment.response as NSDictionary == [
            "ok": false, "error": "unknown-environment", "allowed": ["dev", "staging", "prod"],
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
            ["title": "Stripe", "environment": "dev"],
            ["title": "Stripe", "environment": "prod"],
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
        #expect(approved.approvalKey == "/Users/me/app/.lockbox\n\nA = Team / API/key\nB = Postgres/url")

        let reordered = try CLIProject(file: "/Users/me/app/.lockbox", references: Array(lines.reversed()))
        #expect(reordered.approvalKey == approved.approvalKey)
        let changed = try CLIProject(file: "/Users/me/app/.lockbox", references: [lines[0]])
        #expect(changed.approvalKey != approved.approvalKey)
        let elsewhere = try CLIProject(file: "/tmp/.lockbox", references: lines)
        #expect(elsewhere.approvalKey != approved.approvalKey)
    }

    @Test func approvingAProjectFileForOneEnvironmentDoesNotApproveAnother() throws {
        let lines = [["name": "A", "title": "Stripe", "field": "key"]]
        let keys = try [nil, "dev", "prod"].map { environment in
            try #require(CLIRequest(JSONSerialization.data(
                withJSONObject: project(lines, environment: environment)
            )).project).approvalKey
        }
        #expect(Set(keys).count == 3)
        #expect(failure(project(lines, environment: "prod\nAllow")) == "bad-request")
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
