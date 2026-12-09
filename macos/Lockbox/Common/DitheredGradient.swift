import SwiftUI

struct DitheredGradient: View {
    let tint: Color

    var body: some View {
        LinearGradient(colors: [tint, tint.opacity(0)], startPoint: .top, endPoint: .bottom)
            .colorEffect(ShaderLibrary.ditherGradient(.float(2), .float(0.12)))
    }
}

struct DitheredGlow: View {
    let tint: Color
    let center: UnitPoint

    var body: some View {
        RadialGradient(colors: [tint, tint.opacity(0)], center: center, startRadius: 0, endRadius: 420)
            .colorEffect(ShaderLibrary.ditherGradient(.float(2), .float(0.05)))
    }
}

struct DitheredRule: View {
    let tint: Color

    var body: some View {
        LinearGradient(colors: [tint.opacity(0.6), tint.opacity(0.1)], startPoint: .top, endPoint: .bottom)
            .colorEffect(ShaderLibrary.ditherGradient(.float(1), .float(0.22)))
            .frame(height: 2)
            .padding(.vertical, 2)
    }
}
