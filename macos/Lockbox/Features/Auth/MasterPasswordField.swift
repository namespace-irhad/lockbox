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

            trailingControls
                .animation(Motion.fade, value: isBusy)
        }
        .frame(height: 38)
        .bezel(focused: focused.wrappedValue)
        .modifier(ShakeEffect(animatableData: CGFloat(shakes)))
    }

    private var trailingControls: some View {
        ZStack(alignment: .trailing) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 10)
                    .transition(.opacity)
            } else {
                HStack(spacing: 2) {
                    if let onTouchID {
                        Button(action: onTouchID) {
                            Image(systemName: "touchid")
                                .font(.system(size: 16, weight: .medium))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IconButtonStyle())
                        .accessibilityLabel("Unlock with Touch ID")
                        .help("Unlock with Touch ID")
                    }
                    if showsSubmit {
                        Button(action: onSubmit) {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 21))
                                .foregroundStyle(canSubmit ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                                .animation(Motion.fade, value: canSubmit)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IconButtonStyle())
                        .accessibilityLabel("Unlock")
                        .disabled(!canSubmit)
                        .padding(.trailing, 4)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    static func shake(_ shakes: Binding<Int>) {
        withAnimation(Motion.reduced ? nil : .linear(duration: 0.35)) {
            shakes.wrappedValue += 1
        }
    }
}

private struct ShakeEffect: GeometryEffect {
    private static let amount: CGFloat = 5
    private static let shakes: CGFloat = 2

    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let progress = animatableData - animatableData.rounded(.down)
        let offset = Self.amount * (1 - progress) * sin(progress * .pi * 2 * Self.shakes)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}
