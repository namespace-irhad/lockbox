import CoreImage
import SwiftUI

enum FieldLayout {
    static let nameColumnWidth: CGFloat = 148
    static let revealNanoseconds: UInt64 = 10_000_000_000
}

extension View {
    func bezel(cornerRadius: CGFloat = 8, focused: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    focused
                        ? Color.accentColor.opacity(0.7)
                        : Color(nsColor: .separatorColor).opacity(0.65),
                    lineWidth: focused ? 1.5 : 1
                )
        )
    }

    func folderDropTarget(
        _ name: String,
        library: SecretLibraryStore,
        highlighted: Binding<String?>
    ) -> some View {
        dropDestination(for: String.self) { ids, _ in
            library.acceptDrop(ids: ids, into: name)
        } isTargeted: { over in
            if over {
                highlighted.wrappedValue = name
            } else if highlighted.wrappedValue == name {
                highlighted.wrappedValue = nil
            }
        }
    }
}

struct CopyToastView: View {
    let toast: ClipboardService.Toast
    @State private var remaining: CGFloat = 1

    private var message: String {
        if let label = toast.label, !label.isEmpty {
            return String(localized: "\(label) copied")
        }
        return String(localized: "Copied")
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .fontWeight(.medium)
            if toast.clearSeconds > 0 {
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("Clears in \(toast.clearSeconds)s")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(alignment: .bottom) {
            if toast.clearSeconds > 0 {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.55))
                    .frame(height: 2)
                    .scaleEffect(x: remaining, y: 1, anchor: .leading)
                    .padding(.horizontal, 14)
            }
        }
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .onAppear {
            guard toast.clearSeconds > 0 else { return }
            withAnimation(.linear(duration: Double(toast.clearSeconds))) {
                remaining = 0
            }
        }
    }
}

struct ErrorText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
    }
}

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

private func tileFill(type: SecretType, inverted: Bool) -> AnyShapeStyle {
    inverted
        ? AnyShapeStyle(Color.clear)
        : AnyShapeStyle(EmphasisStyle(
            standard: type.tint.opacity(0.16),
            emphasized: Color.clear
        ))
}

private func tileForeground(type: SecretType, inverted: Bool) -> AnyShapeStyle {
    inverted
        ? AnyShapeStyle(Color.white)
        : AnyShapeStyle(EmphasisStyle(
            standard: type.tint,
            emphasized: Color.white
        ))
}

private struct TileShell<Content: View>: View {
    let type: SecretType
    let side: CGFloat
    let inverted: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(tileFill(type: type, inverted: inverted))
            .frame(width: side, height: side)
            .overlay(
                content()
                    .foregroundStyle(tileForeground(type: type, inverted: inverted))
            )
    }
}

struct SecretTypeTile: View {
    let type: SecretType
    let side: CGFloat
    var inverted = false

    var body: some View {
        TileShell(type: type, side: side, inverted: inverted) {
            Image(systemName: type.symbol)
                .font(.system(size: side * 0.42, weight: .semibold))
        }
    }
}

struct MonogramTile: View {
    let title: String
    let type: SecretType
    let side: CGFloat
    var inverted = false

    private var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let words = trimmed.split(separator: " ").prefix(2)
        if words.count >= 2 {
            return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    var body: some View {
        if initials.isEmpty {
            SecretTypeTile(type: type, side: side, inverted: inverted)
        } else {
            TileShell(type: type, side: side, inverted: inverted) {
                Text(initials)
                    .font(.system(size: side * 0.36, weight: .semibold, design: .rounded))
            }
        }
    }
}

struct PaletteRow: View {
    let secret: SecretSummary
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: 8) {
            MonogramTile(
                title: secret.title,
                type: secret.secretType,
                side: 22,
                inverted: isHighlighted
            )
            Text(secret.title)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(secret.project)
                .font(.caption)
                .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHighlighted ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

struct NewSecretMenuItems: View {
    let appState: AppState

    var body: some View {
        Button("New Secret") {
            appState.newSecret()
        }
        Menu("New From Template") {
            ForEach(SecretType.all, id: \.self) { type in
                Button(type.singular) {
                    appState.newSecret(type: type)
                }
            }
        }
    }
}

struct EmptyStateView: View {
    let systemImage: String?
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var iconSize: CGFloat = 28
    var markWidth: CGFloat = 80
    var buttonTitle: LocalizedStringKey?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
            } else {
                SealMark(width: markWidth, opacity: 0.4)
            }
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CopyTextButton: View {
    let copied: Bool
    var title: String = String(localized: "Copy")
    var minWidth: CGFloat = 56
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(copied ? String(localized: "Copied") : title)
                .frame(minWidth: minWidth)
        }
    }
}

struct MonospacedTextEditor: View {
    @Binding var text: String
    var placeholder: String?
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        ZStack(alignment: .topLeading) {
            editorView
            if text.isEmpty, let placeholder {
                Text(placeholder)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 16)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var editorView: some View {
        let base = TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
        if let focus {
            base.focused(focus)
        } else {
            base
        }
    }
}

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
