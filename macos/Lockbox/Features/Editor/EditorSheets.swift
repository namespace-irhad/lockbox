import SwiftUI

struct PasteSheet: View {
    let clipboard: ClipboardService
    let onCopy: (String) -> Void
    let onApply: (String) -> Void
    @State private var text = ""
    @SwiftUI.Environment(\.dismiss) private var dismiss

    private var applyTitle: LocalizedStringKey {
        EnvFormat.parseStrict(text) == nil ? "Apply" : "Update Fields"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Paste .env")
                    .font(.headline)
                Text("One KEY=value per line. Matching fields are updated and new ones are added.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PlaceholderTextEditor(
                text: $text,
                placeholder: String(localized: "KEY=value lines, or a single value…")
            )
            .bezel()

            HStack(spacing: 12) {
                CopyTextButton(clipboard: clipboard, mark: .pastedText) {
                    onCopy(text)
                }
                .disabled(text.isEmpty)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(applyTitle) {
                    onApply(text)
                }
                .prominentButtonStyle(isDefault: true)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 620, minHeight: 420)
    }
}

struct FieldExpandSheet: View {
    @Binding var field: EditorField
    let clipboard: ClipboardService
    let onCopy: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(field.displayName)
                .font(.headline)
                .lineLimit(1)
            PlaceholderTextEditor(text: $field.value)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .bezel()

            HStack(spacing: 12) {
                CopyTextButton(clipboard: clipboard, mark: .field(field.id), action: onCopy)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 560, minHeight: 380)
    }
}
