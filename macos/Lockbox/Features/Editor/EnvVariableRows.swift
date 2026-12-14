import SwiftUI

struct EnvVariableRows: View {
    let variables: [EditorField]
    let hidden: Bool
    let holdReveal: Bool
    let clipboard: ClipboardService
    let onCopy: (EditorField) -> Void
    @StateObject private var reveal = TimedReveal<String>()
    @State private var largeTypeVariable: EditorField?

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView {
                rows
            }
        }
        .sheet(item: $largeTypeVariable) { variable in
            LargeTypeSheet(name: variable.name, value: variable.value)
        }
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(Array(variables.enumerated()), id: \.offset) { _, variable in
                row(variable)
            }
        }
    }

    private func row(_ variable: EditorField) -> some View {
        let revealed = reveal.isRevealed(variable.name)
        let masked = hidden && !holdReveal && !revealed && !variable.value.isEmpty
        let shownValue = masked
            ? AttributedString(SecretMask.line(variable.value))
            : SecretGlyphs.attributed(variable.value)
        return HStack(spacing: 8) {
            Text(verbatim: variable.name)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(variable.name)
                .padding(.leading, 8)
                .frame(width: FieldLayout.nameColumnWidth, alignment: .leading)
            AdornedField {
                Text(shownValue)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(masked ? Color.secondary : Color.primary)
                    .contentTransition(.opacity)
                    .animation(Motion.fade, value: masked)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onCopy(variable) }
                    .help("Double-click to copy")
                    .accessibilityLabel(masked ? Text("\(variable.name), hidden") : Text(verbatim: variable.value))
            } trailing: {
                if hidden {
                    RevealToggleButton(name: variable.name, revealed: revealed) {
                        reveal.toggle(variable.name)
                    }
                }
                CopyIconButton(
                    clipboard: clipboard,
                    mark: .variable(variable.name),
                    help: "Copy \(variable.name)"
                ) {
                    onCopy(variable)
                }
            }
        }
        .contextMenu {
            Button {
                onCopy(variable)
            } label: {
                Label("Copy", systemImage: "square.on.square")
            }
            Button {
                largeTypeVariable = variable
            } label: {
                Label("Large Type", systemImage: "textformat.size")
            }
        }
    }
}
