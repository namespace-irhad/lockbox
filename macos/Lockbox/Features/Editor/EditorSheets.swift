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
    @State private var expanded: Set<UInt32> = []
    @State private var revealed: Set<String> = []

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
                        currentRow
                        Divider()
                            .padding(.leading, 20)
                        ForEach(Array(versions.enumerated()), id: \.element.version) { index, version in
                            row(version, changes: changes(at: index))
                            if expanded.contains(version.version) {
                                details(version)
                            }
                            if version.version != versions.last?.version {
                                Divider()
                                    .padding(.leading, 20)
                            }
                        }
                    }
                }
                .frame(maxHeight: 420)

                Divider()
                Text("Restoring keeps the current version in history. The last 10 versions are kept.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 500)
        .onAppear {
            do {
                versions = try appState.session.require().listVersions(id: secretId)
            } catch {
                appState.errorMessage = VaultSession.message(for: error)
            }
            loaded = true
        }
    }

    private struct Snapshot {
        let title: String
        let project: String
        let environment: Environment
        let secretType: SecretType
        let fields: [SecretField]
        let notes: String
        let url: String

        init(_ secret: Secret) {
            title = secret.title
            project = secret.project
            environment = secret.environment
            secretType = secret.secretType
            fields = secret.fields
            notes = secret.notes
            url = secret.url
        }

        init(_ version: SecretVersion) {
            title = version.title
            project = version.project
            environment = version.environment
            secretType = version.secretType
            fields = version.fields
            notes = version.notes
            url = version.url
        }
    }

    private func changes(at index: Int) -> String? {
        let older = Snapshot(versions[index])
        let newer: Snapshot
        if index == 0 {
            guard let current = appState.library.selected else { return nil }
            newer = Snapshot(current)
        } else {
            newer = Snapshot(versions[index - 1])
        }
        var labels: [String] = []
        if older.title != newer.title { labels.append(String(localized: "Name")) }
        if older.fields != newer.fields { labels.append(String(localized: "Fields")) }
        if older.notes != newer.notes { labels.append(String(localized: "Notes")) }
        if older.url != newer.url { labels.append(String(localized: "URL")) }
        if older.environment != newer.environment {
            labels.append(String(localized: "Environment"))
        }
        if older.secretType != newer.secretType { labels.append(String(localized: "Type")) }
        if older.project != newer.project { labels.append(String(localized: "Folder")) }
        guard !labels.isEmpty else { return nil }
        return labels.joined(separator: ", ")
    }

    private var currentRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
                .frame(width: 10)
            if let current = appState.library.selected {
                SecretTypeTile(type: current.secretType, side: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Current version")
                        .fontWeight(.medium)
                    Text(verbatim: "\(current.title) · \(current.secretType.singular) · \(current.environment.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func row(_ version: SecretVersion, changes: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded.contains(version.version) ? 90 : 0))
                .frame(width: 10)
            SecretTypeTile(type: version.secretType, side: 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(DisplayDate.relative(version.savedAt))
                        .fontWeight(.medium)
                    Text(DisplayDate.format(version.savedAt))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let changes {
                    Text("Changed: \(changes)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button("Restore") {
                appState.restoreVersion(version.version)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.snappy) {
                if !expanded.insert(version.version).inserted {
                    expanded.remove(version.version)
                }
            }
        }
    }

    private func details(_ version: SecretVersion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(version.fields.enumerated()), id: \.offset) { index, field in
                detailField(field, key: "\(version.version)-\(index)")
            }
            if !version.url.isEmpty {
                detailCaption("URL", value: version.url)
            }
            if !version.notes.isEmpty {
                detailCaption("Notes", value: version.notes)
            }
        }
        .padding(.horizontal, 20)
        .padding(.leading, 48)
        .padding(.bottom, 12)
    }

    private func detailField(_ field: SecretField, key: String) -> some View {
        let editorField = EditorField(field)
        let shown = !field.hidden || revealed.contains(key)
        return HStack(spacing: 6) {
            Text(editorField.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
                .lineLimit(1)
            if shown {
                Text(SecretGlyphs.attributed(field.value))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(SecretMask.line(field.value))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if field.hidden {
                FieldIconButton(
                    systemName: shown ? "eye.slash" : "eye",
                    help: shown ? "Hide" : "Show"
                ) {
                    if !revealed.insert(key).inserted {
                        revealed.remove(key)
                    }
                }
            }
            CopyFlashButton(help: "Copy") {
                appState.copyTransient(field.value, label: editorField.displayName)
            }
        }
    }

    private func detailCaption(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(3)
            Spacer(minLength: 4)
        }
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
