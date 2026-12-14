import SwiftUI

struct SecretRow: View {
    let secret: SecretSummary
    var isFavorite = false
    let subtitle: (text: String, tint: Color?)

    var body: some View {
        HStack(spacing: 9) {
            SecretTypeTile(type: secret.secretType, side: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(secret.title)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    EnvBadge(environment: secret.environment)
                    Text(subtitle.text)
                        .font(.caption)
                        .foregroundStyle(EmphasisStyle(
                            standard: subtitle.tint ?? Color.secondary,
                            emphasized: Color.white.opacity(0.85)
                        ))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(EmphasisStyle(
                        standard: Color(nsColor: .systemYellow),
                        emphasized: Color.white.opacity(0.9)
                    ))
                    .accessibilityLabel("Favorite")
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.vertical, 3)
    }
}

struct EnvBadge: View {
    let environment: Environment

    private var badgeTint: Color {
        environment == .development ? Color.secondary : environment.tint
    }

    var body: some View {
        Text(environment.label.uppercased())
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(EmphasisStyle(
                standard: badgeTint,
                emphasized: Color.white
            ))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Capsule().fill(EmphasisStyle(
                    standard: badgeTint.opacity(0.14),
                    emphasized: Color.clear
                ))
            )
            .fixedSize()
    }
}
