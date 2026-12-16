import Foundation

extension AppState {
    var canRestore: Bool {
        security.stage != .unlocked && !isBusy
    }

    func exportBackup(to url: URL) {
        do {
            try session.require().exportBackup(destination: url.path)
            MacAlerts.info(
                title: String(localized: "Backup Saved"),
                message: String(localized: "The encrypted backup unlocks with your current master password or recovery key. Store it on another disk or drive.")
            )
        } catch {
            MacAlerts.info(
                title: String(localized: "Backup Failed"),
                message: String(localized: "Lockbox could not write the backup. Choose another location and try again.")
            )
        }
    }

    func restoreBackup(from url: URL) {
        guard canRestore else { return }
        let fm = FileManager.default
        let stagingDirectory: URL
        do {
            stagingDirectory = try fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: URL(fileURLWithPath: vaultPath),
                create: true
            )
        } catch {
            errorMessage = VaultSession.message(for: error)
            return
        }
        defer { try? fm.removeItem(at: stagingDirectory) }
        let staged = stagingDirectory.appendingPathComponent("restore.db")
        do {
            try fm.copyItem(at: url, to: staged)
            try validateBackup(path: staged.path)
        } catch {
            errorMessage = String(localized: "That file is not a Lockbox vault backup.")
            return
        }
        guard MacAlerts.confirmRestore(), canRestore else { return }
        let safetyCopyPath = vaultPath + ".pre-restore-\(Int(Date().timeIntervalSince1970 * 1000))"
        do {
            try session.restore(path: vaultPath, from: staged.path, settingAsideAt: safetyCopyPath)
            try security.refreshStage()
            errorMessage = nil
        } catch {
            if session.vault == nil {
                try? session.open(path: vaultPath)
            }
            try? security.refreshStage()
            guard fm.fileExists(atPath: safetyCopyPath) else {
                errorMessage = VaultSession.message(for: error)
                return
            }
            let safetyCopyName = URL(fileURLWithPath: safetyCopyPath).lastPathComponent
            errorMessage = String(localized: "The restore failed and your previous vault could not be put back. It is kept next to the vault as “\(safetyCopyName)”.")
        }
    }
}
