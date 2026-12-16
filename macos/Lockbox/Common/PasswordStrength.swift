import SwiftUI

enum PasswordStrength: Int, CaseIterable {
    case weak = 1
    case fair
    case good
    case strong

    private static let extraLengthMilestones = [20, 25, 32]
    private static let minimumClassesForVarietyBonus = 3
    private static let fairScore = 3
    private static let goodScore = 5
    private static let strongScore = 7

    var label: String {
        switch self {
        case .weak: return String(localized: "Weak")
        case .fair: return String(localized: "Fair")
        case .good: return String(localized: "Good")
        case .strong: return String(localized: "Strong")
        }
    }

    var tint: Color {
        switch self {
        case .weak: return Theme.production
        case .fair: return Theme.staging
        case .good: return Color(nsColor: .systemYellow)
        case .strong: return Theme.success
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
        let meetsMinimumLength = password.count >= VaultLimits.minMasterPasswordLength
        var score = classes + extraLengthMilestones.filter { password.count >= $0 }.count
        if meetsMinimumLength { score += 1 }
        if meetsMinimumLength, classes >= minimumClassesForVarietyBonus { score += 1 }
        if score >= strongScore { return .strong }
        if score >= goodScore { return .good }
        if score >= fairScore { return .fair }
        return .weak
    }
}

struct StrengthSegments: View {
    let strength: PasswordStrength?
    var segmentWidth: CGFloat?
    var height: CGFloat = 4

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PasswordStrength.allCases, id: \.self) { level in
                Capsule()
                    .fill(fill(for: level))
                    .frame(width: segmentWidth, height: height)
            }
        }
        .animation(Motion.fade, value: strength)
    }

    private func fill(for level: PasswordStrength) -> Color {
        if let strength, level.rawValue <= strength.rawValue {
            return strength.tint
        }
        return Color(nsColor: .quaternaryLabelColor)
    }
}

struct PasswordStrengthMeter: View {
    let password: String

    private var isLongEnough: Bool {
        password.count >= VaultLimits.minMasterPasswordLength
    }

    var body: some View {
        let strength = PasswordStrength.assess(password)
        VStack(alignment: .leading, spacing: 6) {
            StrengthSegments(strength: password.isEmpty ? nil : strength)
            HStack(spacing: 5) {
                if isLongEnough {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(strength.tint)
                        .transition(.opacity)
                    Text("Strength: \(strength.label)")
                        .fontWeight(.medium)
                        .foregroundStyle(strength.tint)
                    if strength.rawValue < PasswordStrength.good.rawValue {
                        Text("Add another word or a number.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(VaultLimits.minMasterPasswordMessage)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !isLongEnough {
                    Text(verbatim: "\(password.count)/\(VaultLimits.minMasterPasswordLength)")
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .contentTransition(.numericText())
                }
            }
            .font(.caption)
            .lineLimit(1)
            .animation(Motion.fade, value: isLongEnough)
            .animation(Motion.fade, value: strength)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
