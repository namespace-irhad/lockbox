import SwiftUI

enum PasswordStrength {
    case weak, fair, good, strong

    var label: String {
        switch self {
        case .weak: return String(localized: "Weak")
        case .fair: return String(localized: "Fair")
        case .good: return String(localized: "Good")
        case .strong: return String(localized: "Strong")
        }
    }

    var filledSegments: Int {
        switch self {
        case .weak: return 1
        case .fair: return 2
        case .good: return 3
        case .strong: return 4
        }
    }

    var tint: Color {
        switch self {
        case .weak: return Color(nsColor: .systemRed)
        case .fair: return Color(nsColor: .systemOrange)
        case .good: return Color(nsColor: .systemYellow)
        case .strong: return Color(nsColor: .systemGreen)
        }
    }

    static func assess(_ password: String) -> PasswordStrength {
        if password.isEmpty { return .weak }
        let classes = [
            password.contains(where: { $0.isLowercase }),
            password.contains(where: { $0.isUppercase }),
            password.contains(where: { $0.isNumber }),
            password.contains(where: { !$0.isLetter && !$0.isNumber }),
        ].filter { $0 }.count
        var score = classes
        if password.count >= AppState.minimumPasswordLength { score += 1 }
        if password.count >= 20 { score += 1 }
        if password.count >= 25 { score += 1 }
        if password.count >= 32 { score += 1 }
        if password.count >= AppState.minimumPasswordLength && classes >= 3 { score += 1 }
        if score >= 7 { return .strong }
        if score >= 5 { return .good }
        if score >= 3 { return .fair }
        return .weak
    }
}

struct PasswordStrengthMeter: View {
    let password: String

    var body: some View {
        let strength = PasswordStrength.assess(password)
        let filled = password.isEmpty ? 0 : strength.filledSegments
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(index < filled ? strength.tint : Color(nsColor: .quaternaryLabelColor))
                        .frame(height: 4)
                }
            }
            Text(
                password.count < AppState.minimumPasswordLength
                    ? AppState.minimumPasswordMessage
                    : strength.label
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
