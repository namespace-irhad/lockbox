import Foundation
import Testing

@Suite struct DraftTests {
    private func makeSecret(
        type: SecretType = .envFile,
        fields: [SecretField] = [
            SecretField(name: "user", value: "admin", hidden: false),
            SecretField(name: "pass", value: "s3cret", hidden: true),
        ]
    ) -> Secret {
        Secret(
            id: "abc-123",
            title: "Database",
            space: "Work",
            folder: "Backend",
            environment: .production,
            secretType: type,
            fields: fields,
            notes: "",
            url: "",
            expiresAt: nil,
            createdAt: "2024-01-01T00:00:00Z",
            updatedAt: "2024-01-02T00:00:00Z",
            deletedAt: nil,
            archivedAt: nil
        )
    }

    @Test func fromSecretMapsEverything() {
        let draft = Draft.from(makeSecret())
        #expect(draft.title == "Database")
        #expect(draft.space == "Work")
        #expect(draft.folder == "Backend")
        #expect(draft.environment == .production)
        #expect(draft.secretType == .envFile)
        #expect(draft.fields.map(\.name) == ["user", "pass"])
        #expect(draft.fields.map(\.value) == ["admin", "s3cret"])
        #expect(draft.fields.map(\.hidden) == [false, true])
    }

    @Test func fromSecretReusesFieldIdsByPosition() {
        let first = Draft.from(makeSecret())
        let reloaded = Draft.from(makeSecret(), reusingFieldIds: [first.fields[0].id])
        #expect(reloaded.fields[0].id == first.fields[0].id)
        #expect(reloaded.fields[1].id != first.fields[1].id)
    }

    @Test func anyEditMakesTheDraftDirty() {
        let secret = makeSecret()
        var draft = Draft.from(secret)
        #expect(draft.isDirty(against: nil) == false)
        #expect(draft.isDirty(against: secret) == false)

        draft.title = "Renamed"
        #expect(draft.isDirty(against: secret) == true)

        var fieldEdit = Draft.from(secret)
        fieldEdit.fields[1].value = "changed"
        #expect(fieldEdit.isDirty(against: secret) == true)

        var hiddenEdit = Draft.from(secret)
        hiddenEdit.fields[0].hidden = true
        #expect(hiddenEdit.isDirty(against: secret) == true)

        var spaceEdit = Draft.from(secret)
        spaceEdit.space = "Personal"
        #expect(spaceEdit.isDirty(against: secret) == true)
    }

    @Test func untouchedDraftSavesBackTheSameSecret() {
        let secret = makeSecret()
        let draft = Draft.from(secret)
        let out = draft.toSecretDraft(id: secret.id)
        #expect(out.id == "abc-123")
        #expect(out.title == secret.title)
        #expect(out.space == secret.space)
        #expect(out.folder == secret.folder)
        #expect(out.environment == secret.environment)
        #expect(out.secretType == secret.secretType)
        #expect(out.fields == secret.fields)
        #expect(draft.toSecretDraft(id: nil).id == nil)
    }

    @Test func bodyOfOneFieldIsItsValue() {
        var draft = Draft(fields: [EditorField(name: "content", value: "hello", hidden: true)])
        #expect(draft.body == "hello")
        draft.body = "line1\nline2"
        #expect(draft.fields.count == 1)
        #expect(draft.fields[0].name == "content")
        #expect(draft.fields[0].value == "line1\nline2")
    }

    @Test func bodyOfSeveralFieldsReadsAsEnvText() {
        let draft = Draft(secretType: .envFile, fields: [
            EditorField(name: "user", value: "admin", hidden: false),
            EditorField(name: "pass", value: "s3cret", hidden: true),
        ])
        #expect(draft.body == "USER=admin\nPASS=s3cret")
    }

    @Test func settingTheBodyCollapsesSeveralFieldsIntoTheStarterField() {
        var draft = Draft(secretType: .envFile, fields: [
            EditorField(name: "user", value: "admin", hidden: false),
            EditorField(name: "pass", value: "s3cret", hidden: true),
        ])
        draft.body = "raw replacement"
        #expect(draft.fields.count == 1)
        #expect(draft.fields[0].name == "content")
        #expect(draft.fields[0].value == "raw replacement")
        #expect(draft.fields[0].hidden == true)

        var sshDraft = Draft(secretType: .sshKey, fields: [])
        sshDraft.body = "-----BEGIN KEY-----"
        #expect(sshDraft.fields[0].name == "key")
    }

    @Test func changeTypeRenamesOnlyDefaultTitle() {
        var fresh = Draft(title: SecretType.secureItem.defaultTitle, secretType: .secureItem)
        fresh.changeType(to: .token)
        #expect(fresh.title == SecretType.token.defaultTitle)
        #expect(fresh.secretType == .token)

        var named = Draft(title: "Stripe", secretType: .secureItem)
        named.changeType(to: .token)
        #expect(named.title == "Stripe")
    }

    @Test func hidingTheBodyHidesEveryField() {
        var empty = Draft()
        #expect(empty.bodyHidden == true)
        empty.bodyHidden = false
        #expect(empty.fields.count == 1)
        #expect(empty.fields[0].hidden == false)

        var draft = Draft(fields: [EditorField(name: "a", value: "1", hidden: false)])
        #expect(draft.bodyHidden == false)
        draft.bodyHidden = true
        #expect(draft.fields[0].hidden == true)
    }

    @Test func pastedEnvTextUpdatesMatchingFieldsAndKeepsTheRest() {
        let apiKey = EditorField(name: "api key", value: "old", hidden: false)
        let unnamed = EditorField(name: " ", value: "loose value", hidden: true)
        let untouched = EditorField(name: "obsolete", value: "x", hidden: true)
        var draft = Draft(fields: [apiKey, unnamed, untouched])

        draft.applyPastedText("API_KEY=new\nREGION=eu")

        #expect(draft.fields.map(\.name) == ["api key", "REGION", "obsolete", " "])
        #expect(draft.fields.map(\.value) == ["new", "eu", "x", "loose value"])
        #expect(draft.fields[0].id == apiKey.id)
        #expect(draft.fields[0].hidden == false)
        #expect(draft.fields[2].id == untouched.id)
        #expect(draft.fields[3].id == unnamed.id)
    }

    @Test func pastedRawTextReplacesTheOnlyFieldValue() {
        var draft = Draft(fields: [EditorField(name: "token", value: "old", hidden: false)])
        draft.applyPastedText("ghp_raw")
        #expect(draft.fields.map(\.name) == ["token"])
        #expect(draft.fields[0].value == "ghp_raw")
    }

    @Test func pastedRawTextIsAddedNextToSeveralFields() {
        var draft = Draft(fields: [
            EditorField(name: "user", value: "admin", hidden: false),
            EditorField(name: "pass", value: "s3cret", hidden: true),
        ])
        draft.applyPastedText("not an env file")
        #expect(draft.fields.map(\.value) == ["admin", "s3cret", "not an env file"])
        #expect(draft.fields[2].hidden == true)
    }

    @Test func pastedTextBecomesTheBodyOfTextTypes() {
        var draft = Draft(secretType: .envFile, fields: [EditorField(name: "content", value: "", hidden: true)])
        draft.applyPastedText("A=1\nB=2")
        #expect(draft.fields.count == 1)
        #expect(draft.fields[0].value == "A=1\nB=2")
    }

    @Test func primaryCopyOfFieldTypesIsTheFirstFilledHiddenField() throws {
        let postgres = makeSecret(type: .secureItem, fields: [
            SecretField(name: "host", value: "db.internal", hidden: false),
            SecretField(name: "token", value: "", hidden: true),
            SecretField(name: "password", value: "s3cret", hidden: true),
            SecretField(name: "replica password", value: "other", hidden: true),
        ])
        let primary = try #require(postgres.primaryCopy)
        #expect(primary.label == "password")
        #expect(primary.value == "s3cret")
        #expect(primary.fieldId != nil)
        #expect(Draft(secretType: .apiKey).primaryCopy == nil)
    }

    @Test func primaryCopyFallsBackToTheFirstFilledVisibleField() throws {
        let secret = makeSecret(type: .apiKey, fields: [
            SecretField(name: "account", value: "", hidden: false),
            SecretField(name: "region", value: "eu", hidden: false),
            SecretField(name: "key", value: "", hidden: true),
        ])
        #expect(try #require(secret.primaryCopy).label == "region")
    }

    @Test(arguments: [
        (SecretType.apiKey, "OpenAI", "OPENAI_API_KEY"),
        (.apiKey, "Stripe (prod)", "STRIPE_PROD_API_KEY"),
        (.apiKey, "OpenAI API key", "OPENAI_API_KEY"),
        (.apiKey, "Deploy key", "DEPLOY_KEY"),
        (.apiKey, "", "key"),
        (.apiKey, "  ", "key"),
        (.apiKey, SecretType.apiKey.defaultTitle, "key"),
        (.token, "GitHub", "GITHUB_TOKEN"),
        (.token, "github token", "GITHUB_TOKEN"),
        (.secureItem, "Postgres", "POSTGRES_SECRET"),
        (.secureItem, "2FA backup", "_2FA_BACKUP_SECRET"),
        (.envFile, "Backend", "content"),
        (.sshKey, "Deploy", "key"),
    ])
    func starterFieldIsNamedAfterTheTitle(type: SecretType, title: String, expected: String) {
        #expect(type.starterFieldName(title: title) == expected)
    }

    @Test func newDraftStartsWithOneHiddenStarterField() {
        let untitled = Draft.new(type: .apiKey, title: nil, space: "Work", folder: "Backend")
        #expect(untitled.title == SecretType.apiKey.defaultTitle)
        #expect(untitled.space == "Work")
        #expect(untitled.folder == "Backend")
        #expect(untitled.fields.map(\.name) == ["key"])
        #expect(untitled.fields.map(\.hidden) == [true])

        let named = Draft.new(type: .token, title: "GitHub", space: "Work", folder: "Backend")
        #expect(named.fields.map(\.name) == ["GITHUB_TOKEN"])
    }

    @Test func retitlingRenamesAnUntouchedStarterField() {
        var draft = Draft.new(type: .apiKey, title: nil, space: "Work", folder: "Backend")
        draft.retitleRenamingStarterField("OpenAI")
        #expect(draft.title == "OpenAI")
        #expect(draft.fields.map(\.name) == ["OPENAI_API_KEY"])

        draft.changeType(to: .token, renamingStarterField: true)
        #expect(draft.fields.map(\.name) == ["OPENAI_TOKEN"])

        draft.fields[0].name = "my name"
        draft.retitleRenamingStarterField("Anthropic")
        #expect(draft.fields.map(\.name) == ["my name"])
    }

    @Test func retitlingLeavesSeveralFieldsAlone() {
        var draft = Draft.new(type: .apiKey, title: nil, space: "Work", folder: "Backend")
        draft.fields.append(EditorField(name: "region", value: "eu", hidden: false))
        draft.retitleRenamingStarterField("OpenAI")
        #expect(draft.fields.map(\.name) == ["key", "region"])
    }

    @Test func changingTypeKeepsFieldNamesUnlessAsked() {
        var draft = Draft.new(type: .apiKey, title: "OpenAI", space: "Work", folder: "Backend")
        draft.changeType(to: .token)
        #expect(draft.fields.map(\.name) == ["OPENAI_API_KEY"])
    }

    @Test func fieldsMoveUpAndDownWithinBounds() {
        let first = EditorField(name: "a", value: "1", hidden: false)
        let second = EditorField(name: "b", value: "2", hidden: true)
        let third = EditorField(name: "c", value: "3", hidden: true)
        var draft = Draft(fields: [first, second, third])

        draft.moveField(id: third.id, by: -1)
        #expect(draft.fields.map(\.name) == ["a", "c", "b"])
        draft.moveField(id: first.id, by: 1)
        #expect(draft.fields.map(\.name) == ["c", "a", "b"])
        draft.moveField(id: third.id, by: -1)
        draft.moveField(id: second.id, by: 1)
        draft.moveField(id: UUID(), by: 1)
        #expect(draft.fields.map(\.name) == ["c", "a", "b"])
    }

    @Test func aDraggedFieldMovesToItsDropIndex() {
        let first = EditorField(name: "a", value: "1", hidden: false)
        let second = EditorField(name: "b", value: "2", hidden: true)
        let third = EditorField(name: "c", value: "3", hidden: true)
        var draft = Draft(fields: [first, second, third])

        draft.moveField(id: first.id, to: 2)
        #expect(draft.fields.map(\.name) == ["b", "c", "a"])
        draft.moveField(id: first.id, to: 0)
        #expect(draft.fields.map(\.name) == ["a", "b", "c"])
        draft.moveField(id: first.id, to: 3)
        draft.moveField(id: UUID(), to: 1)
        #expect(draft.fields.map(\.name) == ["a", "b", "c"])
    }

    @Test func theDropIndexFollowsTheDraggedRowsCenter() {
        let heights: [CGFloat] = [30, 50, 30, 30]
        let drop = { (index: Int, translation: CGFloat) in
            Draft.dropIndex(moving: index, by: translation, heights: heights, spacing: 10)
        }
        #expect(drop(0, 0) == 0)
        #expect(drop(0, 20) == 0)
        #expect(drop(0, 40) == 0)
        #expect(drop(0, 60) == 1)
        #expect(drop(0, 1000) == 3)
        #expect(drop(3, -1000) == 0)
        #expect(drop(2, -40) == 2)
        #expect(drop(2, -60) == 1)
        #expect(drop(2, -20) == 2)
        #expect(drop(1, 0) == 1)
        #expect(drop(9, 50) == 9)
    }

    @Test func pastedEnvLinesFillFieldsAndKeepFilledOnes() {
        let starter = EditorField(name: "key", value: "", hidden: true)
        let region = EditorField(name: "region", value: "eu", hidden: false)
        let publishable = EditorField(name: "publishable key", value: "old", hidden: false)
        var draft = Draft(fields: [starter, region, publishable])

        let merged = draft.mergePastedEnvLines("PUBLISHABLE_KEY=pk_live\nSECRET_KEY=sk_live\n")

        #expect(merged)
        #expect(draft.fields.map(\.name) == ["publishable key", "SECRET_KEY", "region"])
        #expect(draft.fields.map(\.value) == ["pk_live", "sk_live", "eu"])
        #expect(draft.fields[0].id == publishable.id)
        #expect(draft.fields[0].hidden == false)
    }

    @Test func pastedEnvLinesAreIgnoredWhenTheyAreNotSeveralVariables() {
        let fields = [EditorField(name: "key", value: "", hidden: true)]
        var draft = Draft(fields: fields)
        for text in ["sk_live_abc", "TOKEN=abc", "first line\nsecond line"] {
            let merged = draft.mergePastedEnvLines(text)
            #expect(!merged, "\(text) is not several variables")
        }
        #expect(draft.fields == fields)

        var envFile = Draft(secretType: .envFile, fields: fields)
        let mergedIntoEnvFile = envFile.mergePastedEnvLines("A=1\nB=2")
        #expect(!mergedIntoEnvFile)
        #expect(envFile.fields == fields)
    }

    @Test func exportedNameShowsOnlyWhenItDiffersByMoreThanCase() {
        #expect(EditorField(name: "publishable key", value: "", hidden: false).exportedNameIfDifferent == "PUBLISHABLE_KEY")
        #expect(EditorField(name: "OPENAI_API_KEY", value: "", hidden: true).exportedNameIfDifferent == nil)
        #expect(EditorField(name: "password", value: "", hidden: true).exportedNameIfDifferent == nil)
        #expect(EditorField(name: " ", value: "", hidden: true).exportedNameIfDifferent == nil)
    }

    @Test func primaryCopyOfTextTypesIsTheWholeBody() throws {
        let draft = Draft(secretType: .sshKey, fields: [EditorField(name: "key", value: "PRIVATE", hidden: true)])
        let primary = try #require(draft.primaryCopy)
        #expect(primary.label == SecretType.sshKey.bodyLabel)
        #expect(primary.value == "PRIVATE")
        #expect(primary.fieldId == nil)
    }

    private func pastingBackUnedited(_ fields: [EditorField]) -> [EditorField] {
        var draft = Draft(fields: fields)
        draft.applyPastedText(EnvFormat.encode(fields))
        return draft.fields
    }

    @Test(arguments: ["=abc", "\tpadded", "padded\t", "\u{A0}padded\u{A0}", "a\rb", " "])
    func pastingTheSheetTextBackKeepsAwkwardValues(value: String) {
        let fields = [
            EditorField(name: "token", value: value, hidden: true),
            EditorField(name: "region", value: "eu", hidden: false),
        ]
        #expect(pastingBackUnedited(fields) == fields)
    }

    @Test func pastingTheSheetTextBackKeepsFieldsWhoseNamesExportAlike() {
        let fields = [
            EditorField(name: "api key", value: "first", hidden: true),
            EditorField(name: "API_KEY", value: "second", hidden: true),
        ]
        #expect(pastingBackUnedited(fields) == fields)
    }

    @Test func aPastedNameGoesToTheFieldWithExactlyThatName() {
        let spaced = EditorField(name: "Api_Key", value: "old", hidden: true)
        var draft = Draft(fields: [spaced, EditorField(name: "region", value: "eu", hidden: false)])

        draft.applyPastedText("API_KEY=upper\nApi_Key=exact")

        #expect(draft.fields.map(\.name) == ["API_KEY", "Api_Key", "region"])
        #expect(draft.fields.map(\.value) == ["upper", "exact", "eu"])
        #expect(draft.fields[1].id == spaced.id)
    }

    @Test func pastingTheSheetTextBackKeepsOneFieldWhoseValueLooksLikeEnvLines() {
        let fields = [EditorField(name: "config", value: "A=1\nB=2", hidden: true)]
        #expect(pastingBackUnedited(fields) == fields)
        let withEmptyRow = fields + [EditorField(name: "", value: "", hidden: true)]
        #expect(pastingBackUnedited(withEmptyRow) == withEmptyRow)
    }
}
