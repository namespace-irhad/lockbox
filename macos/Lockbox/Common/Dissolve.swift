import SwiftUI

struct Dissolve: ViewModifier, Animatable {
    var progress: Double
    var cell: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.colorEffect(ShaderLibrary.dissolve(.float(progress), .float(cell)))
    }
}

extension View {
    func dissolved(_ visible: Bool, duration: Double = 0.45, cell: Double = 3) -> some View {
        modifier(Dissolve(progress: visible ? 1 : 0, cell: cell))
            .animation(.easeInOut(duration: duration), value: visible)
    }
}
