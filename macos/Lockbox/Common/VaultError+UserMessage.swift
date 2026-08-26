import Foundation

extension VaultError {
    var userMessage: String {
        switch self {
        case .AlreadyInitialized:
            return "This vault already exists."
        case .NotInitialized:
            return "Create a vault first."
        case .Locked:
            return "Unlock the vault to continue."
        case .InvalidPassword:
            return "Incorrect master password."
        case .InvalidRecoveryCode:
            return "That recovery key is not valid."
        case .RecoveryNotConfigured:
            return "No recovery key is set for this vault."
        case .DeviceKeyNotConfigured:
            return "Touch ID is not set up for this vault."
        case .SecretNotFound:
            return "That secret is gone."
        case .WeakPassword:
            return "Use at least \(AppState.minimumPasswordLength) characters."
        case .InvalidInput(let reason):
            return reason
        case .TamperDetected:
            return "Vault data failed integrity checks."
        case .Internal(let reason):
            return reason
        }
    }
}
