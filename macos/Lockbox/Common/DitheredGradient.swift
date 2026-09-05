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

struct DitheredGlow: View {
    let tint: Color
    var strength = 0.05
    var cell = 2.0
    var center = UnitPoint.center
    var radius = 420.0

    var body: some View {
        RadialGradient(colors: [tint, tint.opacity(0)], center: center, startRadius: 0, endRadius: radius)
            .colorEffect(ShaderLibrary.ditherGradient(.float(cell), .float(strength)))
    }
}
