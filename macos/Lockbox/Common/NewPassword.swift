import SwiftUI

struct NewPassword {
    let password: String
    let confirmation: String

    var isMismatched: Bool {
        !confirmation.isEmpty && confirmation != password
    }

    var problem: String? {
        if password.count < VaultLimits.minMasterPasswordLength {
            return VaultLimits.minMasterPasswordMessage
        }
        if password != confirmation {
            return String(localized: "Passwords do not match.")
        }
        return nil
    }

    var isValid: Bool {
        problem == nil
    }
}

struct PasswordMismatchText: View {
    var body: some View {
        Text("Passwords do not match.")
            .font(.caption)
            .foregroundStyle(Theme.production)
    }
}
