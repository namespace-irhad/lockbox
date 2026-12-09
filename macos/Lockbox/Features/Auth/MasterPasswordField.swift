import SwiftUI

struct MasterPasswordField: View {
    @Binding var password: String
    let isBusy: Bool
    let focused: FocusState<Bool>.Binding
    let shakes: Int
    var canSubmit = false
    var showsSubmit = true
    var onTouchID: (() -> Void)?
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            SecureField("Master password", text: $password)
                .textFieldStyle(.plain)
                .focused(focused)
                .onSubmit(onSubmit)
                .disabled(isBusy)
                .padding(.leading, 12)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 10)
            } else {
                if let onTouchID {
                    Button(action: onTouchID) {
                        Image(systemName: "touchid")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Unlock with Touch ID")
                    .help("Unlock with Touch ID")
                }
                if showsSubmit {
                    Button(action: onSubmit) {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 21))
                            .foregroundStyle(canSubmit ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Unlock")
                    .disabled(!canSubmit)
                    .padding(.trailing, 4)
                }
            }
        }
        .frame(height: 38)
        .bezel(focused: focused.wrappedValue)
        .modifier(ShakeEffect(animatableData: CGFloat(shakes)))
    }

    static func shake(_ shakes: Binding<Int>) {
        withAnimation(.linear(duration: 0.4)) {
            shakes.wrappedValue += 1
        }
    }
}

private struct ShakeEffect: GeometryEffect {
    private static let amount: CGFloat = 8
    private static let shakesPerUnit: CGFloat = 3

    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: Self.amount * sin(animatableData * .pi * Self.shakesPerUnit * 2),
            y: 0
        ))
    }
}
