import SwiftUI

struct Dissolve: ViewModifier, @preconcurrency Animatable {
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

struct DissolveIn: ViewModifier {
    var duration: Double
    var cell: Double

    @State private var revealed = false

    func body(content: Content) -> some View {
        content
            .dissolved(revealed, duration: duration, cell: cell)
            .onAppear { revealed = true }
    }
}

extension View {
    func dissolved(_ visible: Bool, duration: Double = 0.45, delay: Double = 0, cell: Double = 3) -> some View {
        modifier(Dissolve(progress: visible ? 1 : 0, cell: cell))
            .animation(.easeInOut(duration: duration).delay(delay), value: visible)
    }

    func dissolvesIn(duration: Double = 0.45, cell: Double = 3) -> some View {
        modifier(DissolveIn(duration: duration, cell: cell))
    }
}
