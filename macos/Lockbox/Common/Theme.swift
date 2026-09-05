import AppKit
import SwiftUI

extension Color {
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

private func rgb(_ red: Int, _ green: Int, _ blue: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat(red) / 255,
        green: CGFloat(green) / 255,
        blue: CGFloat(blue) / 255,
        alpha: 1
    )
}

enum Theme {
    static let seal = Color(light: rgb(47, 111, 90), dark: rgb(139, 196, 173))
    static let apiKey = Color(light: rgb(21, 101, 209), dark: rgb(110, 178, 255))
    static let token = Color(light: rgb(116, 58, 202), dark: rgb(192, 154, 255))
    static let sshKey = Color(light: rgb(11, 116, 129), dark: rgb(90, 208, 222))
    static let envFile = Color(light: rgb(38, 115, 44), dark: rgb(124, 214, 146))
    static let secureItem = Color(light: rgb(70, 81, 178), dark: rgb(155, 165, 245))
    static let staging = Color(light: rgb(170, 100, 0), dark: rgb(255, 180, 84))
    static let production = Color(light: rgb(188, 36, 36), dark: rgb(255, 122, 110))
    static let success = envFile
    static let digitGlyph = apiKey
    static let symbolGlyph = production
}
