import SwiftUI

struct SealMark: View {
    var visible = true
    var width: CGFloat = 88
    var opacity = 1.0
    var revealDuration = 0.45

    @State private var revealed = false

    var body: some View {
        Image("SealMark")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: width)
            .foregroundStyle(Theme.seal)
            .opacity(opacity)
            .dissolved(visible && revealed, duration: visible ? revealDuration : revealDuration / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { revealed = true }
    }
}
