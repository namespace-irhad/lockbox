import Foundation

extension VaultLimits {
    private static let core = vaultLimits()

    static let minMasterPasswordLength = Int(core.minMasterPasswordLength)
    static let versionCap = Int(core.versionCap)
    static let trashRetentionDays = Int(core.trashRetentionDays)
    static let recoveryCodeLength = Int(core.recoveryCodeLength)
    static let generatedPasswordLengths =
        Double(core.generatedPasswordMinLength)...Double(core.generatedPasswordMaxLength)
    static let defaultFolder = core.defaultFolder
    static let defaultSpace = core.defaultSpace
    static let defaultSpaces = core.defaultSpaces

    static var minMasterPasswordMessage: String {
        String(localized: "Use at least \(minMasterPasswordLength) characters.")
    }
}
