import SwiftUI

private protocol VersionedContent {
    var title: String { get }
    var space: String { get }
    var folder: String { get }
    var environment: Environment { get }
    var secretType: SecretType { get }
    var fields: [SecretField] { get }
    var notes: String { get }
    var url: String { get }
}

extension Secret: VersionedContent {}
extension SecretVersion: VersionedContent {}

struct HistorySheet: View {
    private static let detailLabelWidth: CGFloat = 110

    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    let secretId: String
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var versions: [SecretVersion] = []
    @State private var loaded = false
    @State private var loadFailure: String?
    @State private var expanded: Set<UInt32> = []
    @StateObject private var reveal = TimedReveal<String>()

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
            } else if let loadFailure {
                ErrorText(message: loadFailure)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else if versions.isEmpty {
                EmptyStateView(
                    systemImage: "clock.arrow.circlepath",
                    title: "No history yet",
                    message: "Earlier versions appear here after you save changes."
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
                                    .transition(.rise)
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
                Text("Restoring keeps the current version in history. Lockbox keeps the first version and the newest \(VaultLimits.versionCap - 1).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 500)
        .onAppear(perform: loadVersions)
        .onChange(of: expanded) { _, _ in
            reveal.hide()
        }
    }

    private func loadVersions() {
        do {
            versions = try library.versions(id: secretId)
        } catch {
            loadFailure = VaultSession.message(for: error)
        }
        loaded = true
    }

    private func changes(at index: Int) -> String? {
        let older: VersionedContent = versions[index]
        let newer: VersionedContent? = index == 0 ? library.selected : versions[index - 1]
        guard let newer else { return nil }
        let comparisons: [(String, Bool)] = [
            (String(localized: "Name"), older.title != newer.title),
            (String(localized: "Fields"), older.fields != newer.fields),
            (String(localized: "Notes"), older.notes != newer.notes),
            (String(localized: "URL"), older.url != newer.url),
            (String(localized: "Environment"), older.environment != newer.environment),
            (String(localized: "Type"), older.secretType != newer.secretType),
            (String(localized: "Space"), older.space != newer.space),
            (String(localized: "Folder"), older.folder != newer.folder),
        ]
        let labels = comparisons.filter(\.1).map(\.0)
        return labels.isEmpty ? nil : labels.joined(separator: ", ")
    }

    private var currentRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
                .frame(width: 10)
            if let current = library.selected {
                SecretTypeTile(type: current.secretType, side: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Current version")
                        .fontWeight(.medium)
                    Text(verbatim: [current.title, current.secretType.singular, current.environment.badgeLabel]
                        .compactMap { $0 }
                        .joined(separator: " · "))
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
        let isExpanded = expanded.contains(version.version)
        return HStack(spacing: 12) {
            Button {
                withAnimation(Motion.snap) {
                    if !expanded.insert(version.version).inserted {
                        expanded.remove(version.version)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 10)
                    SecretTypeTile(type: version.secretType, side: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(DisplayDate.relative(version.savedAt))
                                .fontWeight(.medium)
                            Text(DisplayDate.format(version.savedAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let changes {
                            Text("Changed: \(changes)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isExpanded ? .isSelected : [])
            Button("Restore") {
                appState.restoreVersion(version.version)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func details(_ version: SecretVersion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(version.fields.enumerated()), id: \.offset) { index, field in
                detailField(EditorField(field), revealKey: "\(version.version)-\(index)")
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

    private func detailField(_ field: EditorField, revealKey: String) -> some View {
        let shown = !field.hidden || reveal.isRevealed(revealKey)
        return HStack(spacing: 6) {
            Text(field.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: Self.detailLabelWidth, alignment: .leading)
                .lineLimit(1)
            ZStack(alignment: .leading) {
                if shown {
                    Text(SecretGlyphs.attributed(field.value))
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .transition(.opacity)
                } else {
                    Text(SecretMask.line(field.value))
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel(Text("\(field.displayName), hidden"))
                        .transition(.opacity)
                }
            }
            .animation(shown ? Motion.fade : nil, value: shown)
            Spacer(minLength: 4)
            if field.hidden {
                RevealToggleButton(name: field.displayName, revealed: shown) {
                    reveal.toggle(revealKey)
                }
            }
            CopyIconButton(
                clipboard: appState.clipboard,
                mark: .version(revealKey),
                help: "Copy \(field.displayName)"
            ) {
                appState.copyText(field.value, label: field.displayName, mark: .version(revealKey))
            }
        }
    }

    private func detailCaption(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: Self.detailLabelWidth, alignment: .leading)
            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(3)
            Spacer(minLength: 4)
        }
    }
}
