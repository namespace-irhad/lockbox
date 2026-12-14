import SwiftUI

struct SecretTypeTile: View {
    let type: SecretType
    let side: CGFloat
    var inverted = false

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(fill)
            .frame(width: side, height: side)
            .overlay(
                Image(systemName: type.symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(foreground)
                    .contentTransition(.symbolEffect(.replace))
            )
            .animation(Motion.fade, value: type)
    }

    private var fill: AnyShapeStyle {
        inverted
            ? AnyShapeStyle(Color.clear)
            : AnyShapeStyle(EmphasisStyle(standard: type.tint.opacity(0.16), emphasized: Color.clear))
    }

    private var foreground: AnyShapeStyle {
        inverted
            ? AnyShapeStyle(Color.white)
            : AnyShapeStyle(EmphasisStyle(standard: type.tint, emphasized: Color.white))
    }
}
