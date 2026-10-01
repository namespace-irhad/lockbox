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
        case .RecoveryNotConfigured:
            return String(localized: "No recovery key is set for this vault.")
        case .DeviceKeyNotConfigured:
            return String(localized: "Touch ID is not set up for this vault.")
        case .SecretNotFound:
            return String(localized: "That secret is gone.")
        case .WeakPassword:
            return AppState.minimumPasswordMessage
        case .InvalidInput(let reason):
            return reason
        case .TamperDetected:
            return String(localized: "Vault data failed integrity checks.")
        case .Internal(let reason):
            return reason
        case .VaultInUse:
            return String(localized: "The vault is open in another Lockbox process.")
        case .InvalidState(let reason):
            return reason
        }
    }
}
