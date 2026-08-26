import SwiftUI

struct SecretTextSheet: View {
    @Binding var text: String
    let copied: Bool
    let onCopy: () -> Void
    let onApply: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Paste")
                    .font(.headline)
                Spacer()
                Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                    onCopy()
                }
                .disabled(text.isEmpty)
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    onApply()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if text.isEmpty {
                    Text("Paste a .env file, key, or any text…")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
            )
        }
        .padding(20)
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
            HStack(spacing: 12) {
                Text(field.name.isEmpty ? String(localized: "Value") : field.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                    onCopy()
                }
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            TextEditor(text: $field.value)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
                )
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 380)
    }
}
