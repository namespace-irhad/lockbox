import Foundation
import Testing

@Suite struct DraftTests {
    private func makeSecret(
        title: String = "Database",
        fields: [SecretField] = [
            SecretField(name: "user", value: "admin", hidden: false),
            SecretField(name: "pass", value: "s3cret", hidden: true),
        ]
    ) -> Secret {
        Secret(
            id: "abc-123",
            title: title,
            project: "Personal",
            environment: .production,
            secretType: .envFile,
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
        let secret = makeSecret()
        let draft = Draft.from(secret)
        #expect(draft.title == "Database")
        #expect(draft.project == "Personal")
        #expect(draft.environment == .production)
        #expect(draft.secretType == .envFile)
        #expect(draft.fields.map(\.name) == ["user", "pass"])
        #expect(draft.fields.map(\.value) == ["admin", "s3cret"])
        #expect(draft.fields.map(\.hidden) == [false, true])
    }

    @Test func isDirtyChecks() {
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
    }

    @Test func toSecretDraftRoundTrip() {
        let secret = makeSecret()
        let draft = Draft.from(secret)
        let out = draft.toSecretDraft(id: secret.id)
        #expect(out.id == "abc-123")
        #expect(out.title == secret.title)
        #expect(out.environment == secret.environment)
        #expect(out.secretType == secret.secretType)
        #expect(out.fields == secret.fields)
        #expect(draft.toSecretDraft(id: nil).id == nil)
    }

    @Test func bodySingleField() {
        var draft = Draft(fields: [EditorField(name: "content", value: "hello", hidden: true)])
        #expect(draft.body == "hello")
        draft.body = "line1\nline2"
        #expect(draft.fields.count == 1)
        #expect(draft.fields[0].name == "content")
        #expect(draft.fields[0].value == "line1\nline2")
    }

    @Test func bodyMultiField() {
        var draft = Draft(fields: [
            EditorField(name: "user", value: "admin", hidden: false),
            EditorField(name: "pass", value: "s3cret", hidden: true),
        ])
        #expect(draft.body == "USER=admin\nPASS=s3cret")

        // Setting the body collapses to a single default-named field.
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

    @Test func primaryFieldSkipsEmptyValues() {
        let draft = Draft(fields: [
            EditorField(name: "user", value: "", hidden: false),
            EditorField(name: "pass", value: "s3cret", hidden: true),
        ])
        #expect(draft.primaryField?.name == "pass")
        #expect(Draft().primaryField == nil)
    }

    @Test func bodyHidden() {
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
}
