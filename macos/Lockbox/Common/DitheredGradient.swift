import SwiftUI

struct DitheredGradient: View {
    let tint: Color
    var strength = 0.12
    var cell = 2.0

    var body: some View {
        LinearGradient(colors: [tint, tint.opacity(0)], startPoint: .top, endPoint: .bottom)
            .colorEffect(ShaderLibrary.ditherGradient(.float(cell), .float(strength)))
    }
}
