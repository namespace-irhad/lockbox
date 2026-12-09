import Foundation

extension AppState {
    private static let vaultFileSuffixes = ["", "-wal", "-shm"]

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
        guard security.stage != .unlocked, !isBusy else { return }
        do {
            try validateBackup(path: url.path)
        } catch {
            errorMessage = String(localized: "That file is not a Lockbox vault backup.")
            return
        }
        guard MacAlerts.confirmRestore() else { return }
        let safetyCopyPath = vaultPath + ".pre-restore-\(Int(Date().timeIntervalSince1970 * 1000))"
        var movedSuffixes: [String] = []
        do {
            session.close()
            let fm = FileManager.default
            for suffix in Self.vaultFileSuffixes where fm.fileExists(atPath: vaultPath + suffix) {
                try fm.moveItem(atPath: vaultPath + suffix, toPath: safetyCopyPath + suffix)
                movedSuffixes.append(suffix)
            }
            try fm.copyItem(atPath: url.path, toPath: vaultPath)
            try session.open(path: vaultPath)
            try security.refreshStage()
            errorMessage = nil
        } catch {
            rollBackRestore(movedSuffixes: movedSuffixes, safetyCopyPath: safetyCopyPath)
            errorMessage = VaultSession.message(for: error)
        }
    }

    private func rollBackRestore(movedSuffixes: [String], safetyCopyPath: String) {
        let fm = FileManager.default
        try? fm.removeItem(atPath: vaultPath)
        for suffix in movedSuffixes {
            try? fm.moveItem(atPath: safetyCopyPath + suffix, toPath: vaultPath + suffix)
        }
        try? session.open(path: vaultPath)
        try? security.refreshStage()
    }
}
