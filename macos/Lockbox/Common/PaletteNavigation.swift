import SwiftUI

extension View {
    /// Up/down arrow handling for palette-style lists; clamps `highlighted` to `0..<count`.
    func paletteArrowNavigation(highlighted: Binding<Int>, count: Int) -> some View {
        onKeyPress(.downArrow) {
            highlighted.wrappedValue = min(highlighted.wrappedValue + 1, max(count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted.wrappedValue = max(highlighted.wrappedValue - 1, 0)
            return .handled
        }
    }
}
