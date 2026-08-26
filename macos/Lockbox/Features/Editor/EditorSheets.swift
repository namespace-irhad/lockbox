import SwiftUI

struct SecretTextSheet: View {
    @Binding var text: String
    let copied: Bool
    let onCopy: () -> Void
    let onApply: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste")
                .font(.headline)
            MonospacedTextEditor(
                text: $text,
                placeholder: String(localized: "Paste a .env file, key, or any text…")
            )
            .bezel()

            HStack(spacing: 12) {
                Button {
                    onCopy()
                } label: {
                    Text(copied ? String(localized: "Copied") : String(localized: "Copy"))
                        .frame(minWidth: 56)
                }
                .disabled(text.isEmpty)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    onApply()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 620, minHeight: 420)
    }
}

struct FieldExpandSheet: View {
    @Binding var field: EditorField
    let copied: Bool
    let onCopy: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(field.name.isEmpty ? String(localized: "Value") : field.name)
                .font(.headline)
                .lineLimit(1)
            MonospacedTextEditor(text: $field.value)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .bezel()

            HStack(spacing: 12) {
                Button {
                    onCopy()
                } label: {
                    Text(copied ? String(localized: "Copied") : String(localized: "Copy"))
                        .frame(minWidth: 56)
                }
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
