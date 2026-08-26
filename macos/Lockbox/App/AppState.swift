import AppKit
import Foundation
import LocalAuthentication
import SwiftUI

final class AppState: ObservableObject {
    enum Stage {
        case setup
        case locked
        case unlocked
    }

    enum SidebarFilter: Hashable {
        case all
        case type(SecretType)
        case folder(String)
    }

    static let clipboardClearSeconds: TimeInterval = 30
    static let minimumPasswordLength = 15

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
    @Published var activeSheet: SecuritySheet? {
        didSet { enforcePasswordReset() }
    }
    @Published var hasRecovery = false
    @Published var hasDeviceKey = false
    var hasAutoPrompted = false
    private var needsPasswordReset = false
    private var pendingLock: AutoLockController.LockReason?

    private var vault: Vault?
    private let vaultQueue = DispatchQueue(label: "ba.lockbox.vault", qos: .userInitiated)
    private var clipboardChangeCount = 0
    private var clipboardTimer: Timer?
    private var copiedResetTimer: Timer?

    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    var visibleSecrets: [SecretSummary] {
        var items = secrets
        switch filter {
        case .all:
            break
        case .type(let type):
            items = items.filter { $0.secretType == type }
        case .folder(let folder):
            items = items.filter { $0.project == folder }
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
            errorMessage = "Use at least \(Self.minimumPasswordLength) characters."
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
            self.generateRecoveryCode()
        }
    }

    func unlock(password: String) {
        runSlow { vault in
            try vault.unlock(password: password)
            return try vault.listSecrets()
        } onSuccess: { secrets in
            self.finishUnlock(with: secrets)
        }
    }

    func unlockWithRecovery(_ code: String) {
        runSlow { vault in
            try vault.unlockWithRecovery(code: code)
            return try vault.listSecrets()
        } onSuccess: { secrets in
            self.secrets = secrets
            self.needsPasswordReset = true
            self.stage = .unlocked
            self.refreshWrapFlags()
            self.selectFirstIfNeeded()
            DispatchQueue.main.async {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func enforcePasswordReset() {
        guard activeSheet == nil, needsPasswordReset, stage == .unlocked else { return }
        DispatchQueue.main.async {
            if self.activeSheet == nil, self.needsPasswordReset, self.stage == .unlocked {
                self.activeSheet = .resetPassword
            }
        }
    }

    func unlockWithBiometrics() {
        guard stage == .locked, !isBusy, hasDeviceKey, BiometricUnlock.isEnrolled,
              let vault
        else { return }
        isBusy = true
        errorMessage = nil
        vaultQueue.async { [weak self] in
            do {
                let key = try BiometricUnlock.deviceKey()
                try vault.unlockWithDeviceKey(deviceKey: key)
                let secrets = try vault.listSecrets()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.finishUnlock(with: secrets)
                    self.firePendingLock()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.firePendingLock()
                    if BiometricUnlock.isCancellation(error) { return }
                    if error is LAError {
                        self.errorMessage = "Touch ID is unavailable right now. Use your password."
                        return
                    }
                    BiometricUnlock.remove()
                    try? vault.disableDeviceKey()
                    self.hasDeviceKey = false
                    self.errorMessage = "Touch ID needs to be set up again in Settings."
                }
            }
        }
    }

    func changePassword(current: String, new: String) {
        rotateCredentials { vault in
            try vault.changePassword(current: current, new: new)
        }
    }

    func resetPassword(_ new: String) {
        rotateCredentials { vault in
            try vault.resetPassword(new: new)
        }
    }

    func generateRecoveryCode() {
        run {
            let code = try self.requireVault().generateRecoveryCode()
            self.hasRecovery = true
            self.activeSheet = .recoveryKey(code)
        }
    }

    func enrollBiometrics(silent: Bool = false) {
        do {
            let key = try BiometricUnlock.enroll()
            try requireVault().enrollDeviceKey(deviceKey: key)
            hasDeviceKey = true
        } catch {
            BiometricUnlock.remove()
            hasDeviceKey = false
            if !silent {
                errorMessage = "Touch ID could not be enabled."
            }
        }
    }

    func disableBiometrics() {
        BiometricUnlock.remove()
        try? requireVault().disableDeviceKey()
        hasDeviceKey = false
    }

    func lock() {
        guard confirmLeaveEditor() else { return }
        performLock()
    }

    func forceLock(reason: AutoLockController.LockReason) {
        guard stage == .unlocked else { return }
        if reason == .idle {
            switch activeSheet {
            case .recoveryKey, .resetPassword:
                return
            default:
                break
            }
        }
        if isBusy {
            pendingLock = reason
            return
        }
        if MacAlerts.isPresenting {
            NSApp.abortModal()
        }
        if isDraftDirty, selectedId != nil,
           !draftTitle.trimmingCharacters(in: .whitespaces).isEmpty
        {
            saveCurrentDraft()
        }
        performLock()
    }

    private func firePendingLock() {
        guard let reason = pendingLock else { return }
        pendingLock = nil
        forceLock(reason: reason)
    }

    private func performLock() {
        needsPasswordReset = false
        pendingLock = nil
        activeSheet = nil
        clearClipboardIfOurs()
        vault?.lock()
        secrets = []
        clearSelection()
        searchQuery = ""
        stage = .locked
        errorMessage = nil
    }

    private func rotateCredentials(_ operation: @escaping (Vault) throws -> Void) {
        let reenrollBiometrics = hasDeviceKey && BiometricUnlock.isEnrolled
        runSlow { vault in
            try operation(vault)
            return try vault.generateRecoveryCode()
        } onSuccess: { code in
            self.needsPasswordReset = false
            self.refreshWrapFlags()
            if reenrollBiometrics {
                self.enrollBiometrics(silent: true)
            } else {
                BiometricUnlock.remove()
                self.hasDeviceKey = false
            }
            self.hasRecovery = true
            self.activeSheet = .recoveryKey(code)
        }
    }

    private func finishUnlock(with secrets: [SecretSummary]) {
        self.secrets = secrets
        stage = .unlocked
        refreshWrapFlags()
        selectFirstIfNeeded()
        maybePromptRecoverySetup()
    }

    private func refreshWrapFlags() {
        guard let status = try? vault?.status() else { return }
        hasRecovery = status.hasRecovery
        hasDeviceKey = status.hasDeviceKey
    }

    private func maybePromptRecoverySetup() {
        guard !hasRecovery,
              !UserDefaults.standard.bool(forKey: "recoveryPromptDismissed")
        else { return }
        guard let wantsSetup = MacAlerts.confirmRecoverySetup() else { return }
        if wantsSetup {
            generateRecoveryCode()
        } else {
            UserDefaults.standard.set(true, forKey: "recoveryPromptDismissed")
        }
    }

    func handleTermination() {
        clearClipboardIfOurs()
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

    func newSecret(type: SecretType = .secureItem) {
        guard stage == .unlocked else { return }
        guard confirmLeaveEditor() else { return }
        let draft = SecretDraft(
            id: nil,
            title: "New \(type.singular.lowercased())",
            project: "Personal",
            environment: .development,
            secretType: type,
            fields: type.starterFields
        )
        run {
            let saved = try self.requireVault().saveSecret(draft: draft)
            try self.reloadSecrets()
            self.applySelect(saved.id)
        }
    }

    func duplicate(id: String? = nil) {
        guard let targetId = id ?? selectedId else { return }
        guard confirmLeaveEditor() else { return }
        run {
            let source = try self.requireVault().getSecret(id: targetId)
            let draft = SecretDraft(
                id: nil,
                title: source.title + " copy",
                project: source.project,
                environment: source.environment,
                secretType: source.secretType,
                fields: source.fields
            )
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
            fields: draftFields.map(\.secretField)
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

    var draftBodyHidden: Bool {
        get { draftFields.first?.hidden ?? true }
        set {
            if draftFields.isEmpty {
                let name = draftType == .sshKey ? "key" : "content"
                draftFields = [EditorField(name: name, value: "", hidden: newValue)]
            } else {
                draftFields[0].hidden = newValue
            }
        }
    }

    func copyField(_ field: EditorField) {
        copyToClipboard(field.value, mark: .field(field.id))
    }

    func copyPlainText(_ text: String) {
        guard !text.isEmpty else { return }
        copyToClipboard(text, mark: .all)
    }

    func copyTransient(_ text: String) {
        guard !text.isEmpty else { return }
        copyToClipboard(text, mark: .none)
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
            let fields = secret.fields.map(EditorField.init)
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
        draftFields = secret.fields.map(EditorField.init)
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
            refreshWrapFlags()
            return
        }
        stage = .unlocked
        try reloadSecrets()
        refreshWrapFlags()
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
                self.firePendingLock()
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
        case .folder(let folder):
            return secrets.filter { $0.project == folder }.count
        }
    }

    var folders: [String] {
        Array(Set(secrets.map(\.project)))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func moveToFolder(id: String, folder: String) {
        let target = folder.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return }
        if id == selectedId, isDraftDirty {
            draftProject = target
            return
        }
        run {
            let source = try self.requireVault().getSecret(id: id)
            let draft = SecretDraft(
                id: source.id,
                title: source.title,
                project: target,
                environment: source.environment,
                secretType: source.secretType,
                fields: source.fields
            )
            _ = try self.requireVault().saveSecret(draft: draft)
            try self.reloadSecrets()
            if id == self.selectedId {
                self.applySelect(id)
            }
        }
    }

    func renameFolder(_ old: String, to new: String) {
        let target = new.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, target != old else { return }
        guard confirmLeaveEditor() else { return }
        let ids = secrets.filter { $0.project == old }.map(\.id)
        run {
            for id in ids {
                let source = try self.requireVault().getSecret(id: id)
                let draft = SecretDraft(
                    id: source.id,
                    title: source.title,
                    project: target,
                    environment: source.environment,
                    secretType: source.secretType,
                    fields: source.fields
                )
                _ = try self.requireVault().saveSecret(draft: draft)
            }
            try self.reloadSecrets()
            if case .folder(old) = self.filter {
                self.filter = .folder(target)
            }
            if let selectedId = self.selectedId, ids.contains(selectedId) {
                self.applySelect(selectedId)
            }
        }
    }
}
