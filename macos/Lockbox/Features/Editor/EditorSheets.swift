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

struct HistorySheet: View {
    let appState: AppState
    let secretId: String
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var versions: [SecretVersion] = []
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("History")
                    .font(.headline)
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(20)

            Divider()

            if !loaded {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else if versions.isEmpty {
                EmptyStateView(
                    systemImage: "clock.arrow.circlepath",
                    title: "No history yet",
                    message: "Earlier versions appear here after you save changes.",
                    iconSize: 24
                )
                .frame(minHeight: 200)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(versions, id: \.version) { version in
                            row(version)
                            if version.version != versions.last?.version {
                                Divider()
                                    .padding(.leading, 20)
                            }
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 480)
        .onAppear {
            do {
                versions = try appState.session.require().listVersions(id: secretId)
            } catch {
                appState.errorMessage = VaultSession.message(for: error)
            }
            loaded = true
        }
    }

    private func row(_ version: SecretVersion) -> some View {
        HStack(spacing: 12) {
            SecretTypeTile(type: version.secretType, side: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(DisplayDate.format(version.savedAt))
                    .fontWeight(.medium)
                Text(verbatim: "\(version.title) · \(version.secretType.singular) · \(version.environment.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Restore") {
                appState.restoreVersion(version.version)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

struct FieldExpandSheet: View {
    @Binding var field: EditorField
    let copied: Bool
    let onCopy: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(field.displayName)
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
