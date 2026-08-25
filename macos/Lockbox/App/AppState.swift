import AppKit
import Foundation
import SwiftUI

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

final class AppState: ObservableObject {
    enum Stage {
        case setup
        case locked
        case unlocked
    }

    enum SidebarFilter: Hashable {
        case all
        case type(SecretType)
    }

    static let clipboardClearSeconds: TimeInterval = 30
    static let minimumPasswordLength = 8

    var onStageChange: ((Stage) -> Void)?

    @Published var stage: Stage = .setup {
        didSet { onStageChange?(stage) }
    }
    @Published var secrets: [SecretSummary] = []
    @Published var selectedId: String?
    @Published var selected: Secret?
    @Published var filter: SidebarFilter = .all
    @Published var searchQuery = ""
    @Published var errorMessage: String?
    @Published var isBusy = false
    @Published var draftTitle = ""
    @Published var draftProject = "Personal"
    @Published var draftEnvironment: Environment = .development
    @Published var draftType: SecretType = .secureItem
    @Published var draftFields: [EditorField] = []
    @Published var copiedFieldId: UUID?
    @Published var copiedAll = false

    private var vault: Vault?
    private let vaultQueue = DispatchQueue(label: "ba.lockbox.vault", qos: .userInitiated)
    private var clipboardChangeCount = 0
    private var clipboardTimer: Timer?
    private var copiedResetTimer: Timer?

    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    var visibleSecrets: [SecretSummary] {
        var items = secrets
        if case .type(let type) = filter {
            items = items.filter { $0.secretType == type }
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter { secret in
                secret.title.lowercased().contains(query)
                    || secret.project.lowercased().contains(query)
                    || secret.secretType.singular.lowercased().contains(query)
            }
        }
        return items
    }

    var isDraftDirty: Bool {
        guard let selected else { return false }
        let fieldsMatch = draftFields.count == selected.fields.count
            && zip(draftFields, selected.fields).allSatisfy {
                $0.name == $1.name && $0.value == $1.value && $0.hidden == $1.hidden
            }
        return draftTitle != selected.title
            || draftProject != selected.project
            || draftEnvironment != selected.environment
            || draftType != selected.secretType
            || !fieldsMatch
    }

    func bootstrap() {
        do {
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0].appendingPathComponent("Lockbox", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let path = support.appendingPathComponent("vault.db").path
            vault = try Vault.open(path: path)
            try refreshStage()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createVault(password: String, confirm: String) {
        guard password.count >= Self.minimumPasswordLength else {
            errorMessage = "Use at least 8 characters."
            return
        }
        guard password == confirm else {
            errorMessage = "Passwords do not match."
            return
        }
        runSlow { vault in
            try vault.create(password: password)
            return try vault.listSecrets()
        } onSuccess: { secrets in
            self.secrets = secrets
            self.stage = .unlocked
            self.selectFirstIfNeeded()
        }
    }

    func unlock(password: String) {
        runSlow { vault in
            try vault.unlock(password: password)
            return try vault.listSecrets()
        } onSuccess: { secrets in
            self.secrets = secrets
            self.stage = .unlocked
            self.selectFirstIfNeeded()
        }
    }

    func lock() {
        guard confirmLeaveEditor() else { return }
        clearClipboardIfOurs()
        vault?.lock()
        secrets = []
        clearSelection()
        searchQuery = ""
        stage = .locked
        errorMessage = nil
    }

    private func selectFirstIfNeeded() {
        if selectedId == nil, let first = secrets.first {
            applySelect(first.id)
        }
    }

    func requestSelect(_ id: String?) {
        if id == selectedId { return }
        guard confirmLeaveEditor() else { return }
        applySelect(id)
    }

    func newSecret() {
        guard stage == .unlocked else { return }
        guard confirmLeaveEditor() else { return }
        let draft = SecretDraft(
            id: nil,
            title: "New secret",
            project: "Personal",
            environment: .development,
            secretType: .secureItem,
            fields: [SecretField(name: "secret", value: "", hidden: true)]
        )
        run {
            let saved = try self.requireVault().saveSecret(draft: draft)
            try self.reloadSecrets()
            self.applySelect(saved.id)
        }
    }

    @discardableResult
    func saveCurrentDraft() -> Bool {
        guard let id = selectedId else { return false }
        guard !draftTitle.trimmingCharacters(in: .whitespaces).isEmpty else {
            errorMessage = "Give the secret a name before saving."
            return false
        }
        let draft = SecretDraft(
            id: id,
            title: draftTitle,
            project: draftProject,
            environment: draftEnvironment,
            secretType: draftType,
            fields: draftFields.map {
                SecretField(name: $0.name, value: $0.value, hidden: $0.hidden)
            }
        )
        var ok = false
        run {
            let saved = try self.requireVault().saveSecret(draft: draft)
            try self.reloadSecrets()
            self.applySelect(saved.id)
            ok = true
        }
        return ok
    }

    func deleteSelected() {
        guard let selected else { return }
        guard MacAlerts.confirmDelete(name: selected.title) else { return }
        let id = selected.id
        run {
            try self.requireVault().deleteSecret(id: id)
            self.clearSelection()
            try self.reloadSecrets()
        }
    }

    var canCopyAll: Bool {
        draftFields.contains {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.value.isEmpty
        }
    }

    var draftBody: String {
        get {
            if draftFields.count == 1 {
                return draftFields[0].value
            }
            return EnvFormat.encode(draftFields)
        }
        set {
            if draftFields.count == 1 {
                draftFields[0].value = newValue
                return
            }
            let name = draftType == .sshKey ? "key" : "content"
            draftFields = [EditorField(name: name, value: newValue, hidden: true)]
        }
    }

    func copyField(_ field: EditorField) {
        copyToClipboard(field.value, mark: .field(field.id))
    }

    func copyPlainText(_ text: String) {
        guard !text.isEmpty else { return }
        copyToClipboard(text, mark: .all)
    }

    func copyAll(id: String? = nil) {
        let targetId = id ?? selectedId
        guard let targetId else { return }

        if targetId == selectedId {
            let text = textForCopy(type: draftType, fields: draftFields)
            guard !text.isEmpty else { return }
            copyToClipboard(text, mark: .all)
            return
        }

        run {
            let secret = try self.requireVault().getSecret(id: targetId)
            let fields = secret.fields.map {
                EditorField(name: $0.name, value: $0.value, hidden: $0.hidden)
            }
            let text = self.textForCopy(type: secret.secretType, fields: fields)
            guard !text.isEmpty else { return }
            self.copyToClipboard(text, mark: .none)
        }
    }

    func applyPastedText(_ text: String) {
        if draftType.usesTextEditor {
            draftBody = text
            return
        }
        if let parsed = EnvFormat.parse(text) {
            draftFields = parsed
            return
        }
        let trimmedName = draftFields.count == 1
            ? draftFields[0].name.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let name = trimmedName.isEmpty ? "secret" : trimmedName
        let hidden = draftFields.first?.hidden ?? true
        draftFields = [EditorField(name: name, value: text, hidden: hidden)]
    }

    private func textForCopy(type: SecretType, fields: [EditorField]) -> String {
        if type.usesTextEditor, fields.count == 1 {
            return fields[0].value
        }
        return EnvFormat.encode(fields)
    }

    func confirmLeaveEditor() -> Bool {
        guard isDraftDirty else { return true }
        switch MacAlerts.unsaved(name: draftTitle) {
        case .save:
            return saveCurrentDraft()
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    private func applySelect(_ id: String?) {
        selectedId = id
        guard let id else {
            selected = nil
            resetDraft()
            return
        }
        run {
            let secret = try self.requireVault().getSecret(id: id)
            self.selected = secret
            self.loadDraft(from: secret)
        }
    }

    private func loadDraft(from secret: Secret) {
        draftTitle = secret.title
        draftProject = secret.project
        draftEnvironment = secret.environment
        draftType = secret.secretType
        draftFields = secret.fields.map {
            EditorField(name: $0.name, value: $0.value, hidden: $0.hidden)
        }
    }

    private func resetDraft() {
        draftTitle = ""
        draftProject = "Personal"
        draftEnvironment = .development
        draftType = .secureItem
        draftFields = []
    }

    private func clearSelection() {
        selectedId = nil
        selected = nil
        resetDraft()
    }

    private enum CopyMark {
        case none
        case field(UUID)
        case all
    }

    private func copyToClipboard(_ text: String, mark: CopyMark) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, Self.concealedType], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: Self.concealedType)
        clipboardChangeCount = pasteboard.changeCount
        switch mark {
        case .none:
            copiedFieldId = nil
            copiedAll = false
        case .field(let id):
            copiedFieldId = id
            copiedAll = false
        case .all:
            copiedFieldId = nil
            copiedAll = true
        }
        clipboardTimer?.invalidate()
        copiedResetTimer?.invalidate()
        clipboardTimer = Timer.scheduledTimer(
            withTimeInterval: Self.clipboardClearSeconds,
            repeats: false
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.clearClipboardIfOurs() }
        }
        copiedResetTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.copiedFieldId = nil
                self?.copiedAll = false
            }
        }
    }

    private func clearClipboardIfOurs() {
        let pasteboard = NSPasteboard.general
        if clipboardChangeCount != 0, pasteboard.changeCount == clipboardChangeCount {
            pasteboard.clearContents()
        }
        clipboardChangeCount = 0
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }

    private func refreshStage() throws {
        guard let status = try vault?.status() else { return }
        if !status.initialized {
            stage = .setup
            return
        }
        if !status.unlocked {
            stage = .locked
            secrets = []
            clearSelection()
            return
        }
        stage = .unlocked
        try reloadSecrets()
    }

    private func reloadSecrets() throws {
        secrets = try requireVault().listSecrets()
        if let selectedId, !secrets.contains(where: { $0.id == selectedId }) {
            clearSelection()
        }
    }

    private func requireVault() throws -> Vault {
        guard let vault else {
            throw VaultError.Internal(reason: "Vault is not open.")
        }
        return vault
    }

    private func run(_ work: () throws -> Void) {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try work()
        } catch let error as VaultError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSlow<T>(
        _ work: @escaping (Vault) throws -> T,
        onSuccess: @escaping (T) -> Void
    ) {
        guard let vault else {
            errorMessage = "Vault is not open."
            return
        }
        isBusy = true
        errorMessage = nil
        vaultQueue.async { [weak self] in
            let outcome = Result { try work(vault) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                switch outcome {
                case .success(let value):
                    onSuccess(value)
                case .failure(let error as VaultError):
                    self.errorMessage = error.userMessage
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}

extension AppState {
    func count(for filter: SidebarFilter) -> Int {
        switch filter {
        case .all:
            return secrets.count
        case .type(let type):
            return secrets.filter { $0.secretType == type }.count
        }
    }
}

enum EnvFormat {
    static func encode(_ fields: [EditorField]) -> String {
        let rows = fields.filter { field in
            !field.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !field.value.isEmpty
        }
        guard !rows.isEmpty else { return "" }
        if rows.count == 1 {
            let row = rows[0]
            if row.value.contains(where: \.isNewline)
                || row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return row.value
            }
            return "\(sanitizeKey(row.name))=\(escapeValue(row.value))"
        }
        return rows.compactMap { row -> String? in
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return "\(sanitizeKey(name))=\(escapeValue(row.value))"
        }.joined(separator: "\n")
    }

    static func sanitizeKey(_ key: String) -> String {
        var chars: [Character] = []
        var lastUnderscore = false
        for scalar in key.uppercased().unicodeScalars {
            let isAllowed =
                (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
            if isAllowed {
                chars.append(Character(scalar))
                lastUnderscore = scalar == "_"
            } else if !lastUnderscore {
                chars.append("_")
                lastUnderscore = true
            }
        }
        var sanitized = String(chars)
        if let first = sanitized.first, first.isNumber {
            sanitized = "_" + sanitized
        }
        return sanitized.isEmpty ? "_" : sanitized
    }

    static func escapeValue(_ value: String) -> String {
        if value.contains(where: { $0 == "\n" || $0 == "\"" || $0 == "'" }) {
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        if value.contains(" ") || value.contains("#") {
            return "\"\(value)\""
        }
        return value
    }

    static func parse(_ raw: String) -> [EditorField]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var fields: [EditorField] = []
        for line in trimmed.components(separatedBy: .newlines) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            var normalized = row
            if normalized.count > 7, normalized.lowercased().hasPrefix("export ") {
                normalized = String(normalized.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            }
            guard let separator = normalized.firstIndex(of: "=") else { continue }
            let key = String(normalized[..<separator]).trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else { continue }
            let rawValue = String(normalized[normalized.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            fields.append(EditorField(name: key, value: stripQuotes(rawValue), hidden: true))
        }
        return fields.isEmpty ? nil : fields
    }

    private static func isValidKey(_ key: String) -> Bool {
        var scalars = key.unicodeScalars.makeIterator()
        guard let first = scalars.next() else { return false }
        let firstOk = first == "_"
            || (first >= "A" && first <= "Z")
            || (first >= "a" && first <= "z")
        guard firstOk else { return false }
        while let scalar = scalars.next() {
            let ok = scalar == "_"
                || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
            if !ok { return false }
        }
        return true
    }

    private static func stripQuotes(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\""))
            || (value.hasPrefix("'") && value.hasSuffix("'"))
        {
            return String(value.dropFirst().dropLast())
        }
        return value
    }
}

enum DisplayDate {
    private static let isoWithFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let output: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func format(_ rfc3339: String) -> String {
        guard let date = isoWithFraction.date(from: rfc3339) ?? iso.date(from: rfc3339) else {
            return rfc3339
        }
        return output.string(from: date)
    }
}

extension VaultError {
    var userMessage: String {
        switch self {
        case .AlreadyInitialized:
            return "This vault already exists."
        case .NotInitialized:
            return "Create a vault first."
        case .Locked:
            return "Unlock the vault to continue."
        case .InvalidPassword:
            return "Incorrect master password."
        case .SecretNotFound:
            return "That secret is gone."
        case .WeakPassword:
            return "Use at least 8 characters."
        case .InvalidInput(let reason):
            return reason
        case .TamperDetected:
            return "Vault data failed integrity checks."
        case .Internal(let reason):
            return reason
        }
    }
}

extension SecretType {
    var label: String {
        switch self {
        case .apiKey: return "API keys"
        case .token: return "Tokens"
        case .sshKey: return "SSH keys"
        case .envFile: return "Env files"
        case .secureItem: return "Secure items"
        }
    }

    var singular: String {
        switch self {
        case .apiKey: return "API key"
        case .token: return "Token"
        case .sshKey: return "SSH key"
        case .envFile: return "Env file"
        case .secureItem: return "Secure item"
        }
    }

    static let all: [SecretType] = [
        .apiKey, .token, .sshKey, .envFile, .secureItem,
    ]

    var usesTextEditor: Bool {
        self == .envFile || self == .sshKey
    }

    var symbol: String {
        switch self {
        case .apiKey: return "chevron.left.forwardslash.chevron.right"
        case .token: return "key.fill"
        case .sshKey: return "terminal.fill"
        case .envFile: return "doc.plaintext.fill"
        case .secureItem: return "lock.fill"
        }
    }

    var tint: Color {
        switch self {
        case .apiKey: return .blue
        case .token: return .purple
        case .sshKey: return .teal
        case .envFile: return .green
        case .secureItem: return .gray
        }
    }
}

extension Environment {
    var label: String {
        switch self {
        case .development: return "Dev"
        case .staging: return "Staging"
        case .production: return "Prod"
        }
    }

    var tint: Color {
        switch self {
        case .development: return .secondary
        case .staging: return .orange
        case .production: return .red
        }
    }
}
