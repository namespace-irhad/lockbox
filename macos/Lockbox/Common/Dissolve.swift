import SwiftUI

struct Dissolve: ViewModifier, Animatable {
    private static let cell = 3.0

    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.colorEffect(ShaderLibrary.dissolve(.float(progress), .float(Self.cell)))
    }
}

extension View {
    func dissolved(_ visible: Bool, duration: Double) -> some View {
        modifier(Dissolve(progress: visible ? 1 : 0))
            .animation(.easeInOut(duration: duration), value: visible)
    }
}
