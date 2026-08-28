import Foundation

enum AppPaths {
    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lockbox", isDirectory: true)
    }

    static var vaultFile: URL {
        supportDirectory.appendingPathComponent("vault.db")
    }

    static var cliSocket: URL {
        supportDirectory.appendingPathComponent("cli.sock")
    }

    static var biometricBlob: URL {
        supportDirectory.appendingPathComponent("biometric.blob")
    }
}
