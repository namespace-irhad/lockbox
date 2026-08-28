import CoreImage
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

struct LargeTypeSheet: View {
    let name: String
    let value: String
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var showingQR = false

    private var characters: [Character] {
        Array(value)
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Picker("", selection: $showingQR) {
                    Text("Characters").tag(false)
                    Text("QR Code").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if showingQR {
                qrPane
            } else {
                charactersPane
            }
        }
        .padding(20)
        .frame(width: 620)
        .frame(minHeight: 220, maxHeight: 480)
    }

    private var charactersPane: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 40), spacing: 6)],
                spacing: 10
            ) {
                ForEach(Array(characters.enumerated()), id: \.offset) { index, character in
                    VStack(spacing: 2) {
                        Text(String(character))
                            .font(.system(size: 30, weight: .medium, design: .monospaced))
                            .foregroundStyle(SecretGlyphs.color(for: character) ?? .primary)
                        Text("\(index + 1)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.quaternary)
                    }
                    .frame(minWidth: 40, minHeight: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .quaternarySystemFill))
                    )
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var qrPane: some View {
        Group {
            if let image = QRCode.image(for: value) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 260, height: 260)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.white)
                    )
            } else {
                Text("The value is too long for a QR code.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

}

enum QRCode {
    static func image(for value: String) -> NSImage? {
        let data = Data(value.utf8)
        guard data.count <= 2000 else { return nil }
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(data, forKey: "inputMessage")
        filter?.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter?.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
