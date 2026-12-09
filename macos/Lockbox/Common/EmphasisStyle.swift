import SwiftUI

struct EmphasisStyle: ShapeStyle {
    let standard: AnyShapeStyle
    let emphasized: AnyShapeStyle

    init(standard: some ShapeStyle, emphasized: some ShapeStyle) {
        self.standard = AnyShapeStyle(standard)
        self.emphasized = AnyShapeStyle(emphasized)
    }

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.backgroundProminence == .increased ? emphasized : standard
    }
}
