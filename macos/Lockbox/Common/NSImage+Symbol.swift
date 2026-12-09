import AppKit

extension NSImage {
    static func symbol(
        _ name: String,
        pointSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor? = nil
    ) -> NSImage? {
        var configuration = SymbolConfiguration(pointSize: pointSize, weight: weight)
        if let color {
            configuration = configuration.applying(.init(paletteColors: [color]))
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }
}
