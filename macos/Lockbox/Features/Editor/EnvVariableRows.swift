import SwiftUI

struct EnvVariableRows: View {
    let variables: [EditorField]
    let hidden: Bool
    let holdReveal: Bool
    let clipboard: ClipboardService
    let onCopy: (_ variable: EditorField, _ key: String) -> Void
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
            ForEach(keyedVariables, id: \.key) { key, variable in
                row(variable, key: key)
            }
        }
    }

    private var keyedVariables: [(key: String, variable: EditorField)] {
        var seen: [String: Int] = [:]
        return variables.map { variable in
            let occurrence = seen[variable.name, default: 0]
            seen[variable.name] = occurrence + 1
            return (occurrence == 0 ? variable.name : "\(variable.name)#\(occurrence)", variable)
        }
    }

    private func row(_ variable: EditorField, key: String) -> some View {
        let revealed = reveal.isRevealed(key)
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
                    .animation(masked ? nil : Motion.fade, value: masked)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onCopy(variable, key) }
                    .help("Double-click to copy")
                    .accessibilityLabel(masked ? Text("\(variable.name), hidden") : Text(verbatim: variable.value))
            } trailing: {
                if hidden {
                    RevealToggleButton(name: variable.name, revealed: revealed) {
                        reveal.toggle(key)
                    }
                }
                CopyIconButton(
                    clipboard: clipboard,
                    mark: .variable(key),
                    help: "Copy \(variable.name)"
                ) {
                    onCopy(variable, key)
                }
            }
        }
        .contextMenu {
            Button {
                onCopy(variable, key)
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
