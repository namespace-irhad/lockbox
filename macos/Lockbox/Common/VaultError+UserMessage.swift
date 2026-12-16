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
        case .Conflict:
            return String(localized: "This secret was changed outside Lockbox. Review the latest version, then save again.")
        case .WeakPassword:
            return VaultLimits.minMasterPasswordMessage
        case .TamperDetected:
            return String(localized: "The vault file is damaged or was changed outside Lockbox. Restore it from a backup.")
        case .VaultInUse:
            return String(localized: "The vault is already open in another copy of Lockbox. Quit that one and try again.")
        case .InvalidInput(let reason), .InvalidState(let reason):
            return Self.message(forReason: reason)
        case .Internal:
            return String(localized: "Lockbox could not finish that.")
        }
    }

    private static func message(forReason reason: String) -> String {
        switch reason {
        case "secret title cannot be empty":
            return String(localized: "Give the secret a name before saving.")
        case "master password cannot be empty":
            return String(localized: "Enter your master password.")
        case "secret is in the trash", "secret is already in the trash":
            return String(localized: "That secret is in the trash.")
        case "secret is not in the trash":
            return String(localized: "That secret is no longer in the trash.")
        case "secret is not archived", "secret is already archived or in the trash":
            return String(localized: "That secret was already moved.")
        default:
            return String(localized: "Lockbox could not finish that.")
        }
    }
}
