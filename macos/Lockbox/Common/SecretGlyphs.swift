import SwiftUI

enum SecretGlyphs {
    static func color(for character: Character) -> Color? {
        if character.isNumber { return Theme.digitGlyph }
        if !character.isLetter, !character.isWhitespace { return Theme.symbolGlyph }
        return nil
    }

    static func attributed(_ value: String) -> AttributedString {
        var result = AttributedString()
        for character in value {
            var piece = AttributedString(String(character))
            if let color = color(for: character) {
                piece.foregroundColor = color
            }
            result += piece
        }
        return result
    }
}
