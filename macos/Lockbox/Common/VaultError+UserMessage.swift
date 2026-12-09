import Foundation

extension VaultError {
    var userMessage: String {
        switch self {
        case .AlreadyInitialized:
            return String(localized: "This vault already exists.")
        case .NotInitialized:
            return String(localized: "Create a vault first.")
        case .Locked:
            return String(localized: "Unlock the vault to continue.")
        case .InvalidPassword:
            return String(localized: "Incorrect master password.")
        case .InvalidRecoveryCode:
            return String(localized: "That recovery key is not valid.")
        case .InvalidDeviceKey:
            return String(localized: "Touch ID could not unlock this vault.")
        case .UnsupportedVersion:
            return String(localized: "This vault was made by a different version of Lockbox. Update Lockbox to open it.")
        case .RecoveryNotConfigured:
            return String(localized: "No recovery key is set for this vault.")
        case .DeviceKeyNotConfigured:
            return String(localized: "Touch ID is not set up for this vault.")
        case .SecretNotFound:
            return String(localized: "That secret no longer exists.")
        case .WeakPassword:
            return VaultLimits.minMasterPasswordMessage
        case .TamperDetected:
            return String(localized: "The vault file is damaged or was changed outside Lockbox. Restore it from a backup.")
        case .VaultInUse:
            return String(localized: "The vault is already open in another copy of Lockbox. Quit that one and try again.")
        case .InvalidInput(let reason), .Internal(let reason), .InvalidState(let reason):
            return String(localized: "Lockbox could not finish that. (\(reason))")
        }
    }
}
