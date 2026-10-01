import Foundation

enum VaultLimits {
    static let versionCap = 10
    static let trashRetentionDays = 30
    static let defaultFolder = "Personal"
    static let recoveryCodeLength = 32
}

extension TimeInterval {
    static let day: TimeInterval = 86_400
}
