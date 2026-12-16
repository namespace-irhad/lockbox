import SwiftUI

struct NewPassword {
    let password: String
    let confirmation: String

    var matches: Bool {
        !confirmation.isEmpty && Array(confirmation.utf8) == Array(password.utf8)
    }

    var isMismatched: Bool {
        !confirmation.isEmpty && !matches
    }

    var problem: String? {
        if password.count < VaultLimits.minMasterPasswordLength {
            return VaultLimits.minMasterPasswordMessage
        }
        if !matches {
            return String(localized: "Passwords do not match.")
        }
        return nil
    }

    var isValid: Bool {
        problem == nil
    }
}

struct PasswordMatchStatus: View {
    let entry: NewPassword

    private var matches: Bool {
        entry.matches
    }

    private var isShown: Bool {
        !entry.confirmation.isEmpty
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: matches ? "checkmark.circle.fill" : "xmark.circle.fill")
            matches ? Text("Passwords match") : Text("Passwords do not match.")
        }
        .font(.caption)
        .foregroundStyle(matches ? Theme.success : Theme.production)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentTransition(.opacity)
        .opacity(isShown ? 1 : 0)
        .animation(Motion.fade, value: matches)
        .animation(Motion.fade, value: isShown)
        .accessibilityHidden(!isShown)
    }
}
