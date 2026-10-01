import Foundation

extension AppState {
    func exportBackup(to url: URL) {
        session.perform {
            try self.session.require().exportBackup(destination: url.path)
        }
        if let message = errorMessage {
            errorMessage = nil
            MacAlerts.info(
                title: String(localized: "Backup Failed"),
                message: message
            )
        } else {
            MacAlerts.info(
                title: String(localized: "Backup Saved"),
                message: String(localized: "The encrypted backup unlocks with your current master password or recovery key. Store it on another disk or drive.")
            )
        }
    }

    func restoreBackup(from url: URL) {
        guard security.stage != .unlocked, !isBusy else { return }
        do {
            try Self.validateBackup(at: url)
        } catch {
            errorMessage = String(localized: "That file is not a Lockbox vault backup.")
            return
        }
        guard MacAlerts.confirmRestore() else { return }
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        var movedSuffixes: [String] = []
        do {
            session.close()
            for suffix in ["", "-wal", "-shm"] {
                let current = vaultPath + suffix
                if fm.fileExists(atPath: current) {
                    try fm.moveItem(
                        atPath: current,
                        toPath: vaultPath + ".pre-restore-\(stamp)" + suffix
                    )
                    movedSuffixes.append(suffix)
                }
            }
            try fm.copyItem(atPath: url.path, toPath: vaultPath)
            try session.open(path: vaultPath)
            try security.refreshStage()
            errorMessage = nil
        } catch {
            let message = VaultSession.message(for: error)
            try? fm.removeItem(atPath: vaultPath)
            for suffix in movedSuffixes {
                try? fm.moveItem(
                    atPath: vaultPath + ".pre-restore-\(stamp)" + suffix,
                    toPath: vaultPath + suffix
                )
            }
            try? session.open(path: vaultPath)
            // refreshStage resets errorMessage, so set it after the rollback.
            try? security.refreshStage()
            errorMessage = message
        }
    }

    // Read-only probe: never chmods, migrates or leaves sidecar files next to the user's backup.
    private static func validateBackup(at url: URL) throws {
        try Lockbox.validateBackup(path: url.path)
    }
}
