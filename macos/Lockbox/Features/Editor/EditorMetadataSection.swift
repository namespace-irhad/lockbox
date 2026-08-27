import SwiftUI

struct EditorMetadataSection: View {
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            metadata
            linkRow
        }
    }

    private var metadata: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                typeColumn
                environmentColumn
                folderColumn
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    typeColumn
                    environmentColumn
                }
                folderColumn
            }
        }
    }

    private var typeColumn: some View {
        metaColumn("Type") {
            Picker("Type", selection: $editor.draft.secretType) {
                ForEach(SecretType.all, id: \.self) { type in
                    Text(type.singular).tag(type)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var environmentColumn: some View {
        metaColumn("Environment") {
            Picker("Environment", selection: $editor.draft.environment) {
                Text("Dev").tag(Environment.development)
                Text("Staging").tag(Environment.staging)
                Text("Prod").tag(Environment.production)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
        }
    }

    private var folderColumn: some View {
        metaColumn("Folder") {
            HStack(spacing: 2) {
                Picker("Folder", selection: $editor.draft.project) {
                    ForEach(folderOptions, id: \.self) { folder in
                        Text(folder).tag(folder)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                FieldIconButton(systemName: "plus", help: "New Folder…") {
                    if let name = MacAlerts.promptText(
                        title: String(localized: "New Folder"),
                        message: String(localized: "Name the folder."),
                        initial: ""
                    ) {
                        library.addFolder(name)
                        editor.draft.project = name
                    }
                }
            }
        }
    }

    private var linkRow: some View {
        HStack(alignment: .top, spacing: 16) {
            metaColumn("URL") {
                HStack(spacing: 2) {
                    AdornedField {
                        TextField("https://…", text: $editor.draft.url)
                            .font(.system(.callout, design: .monospaced))
                    } trailing: {
                        EmptyView()
                    }
                    .frame(width: 260)
                    if let target = openableURL {
                        FieldIconButton(systemName: "arrow.up.right.square", help: "Open URL") {
                            NSWorkspace.shared.open(target)
                        }
                    }
                }
            }
            metaColumn("Expires") {
                Menu {
                    Button("Never") { setExpiry(days: nil) }
                    Divider()
                    Button("In 30 days") { setExpiry(days: 30) }
                    Button("In 60 days") { setExpiry(days: 60) }
                    Button("In 90 days") { setExpiry(days: 90) }
                    Button("In 1 year") { setExpiry(days: 365) }
                } label: {
                    Text(expiryLabel)
                }
                .fixedSize()
            }
        }
    }

    private var openableURL: URL? {
        let raw = editor.draft.url.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        let candidate = raw.contains("://") ? raw : "https://" + raw
        guard let url = URL(string: candidate), url.host() != nil else { return nil }
        return url
    }

    private var expiryLabel: String {
        guard let expires = editor.draft.expiresAt else {
            return String(localized: "Never")
        }
        return DisplayDate.parse(expires).map { date in
            date.formatted(date: .abbreviated, time: .omitted)
        } ?? expires
    }

    private func setExpiry(days: Int?) {
        guard let days else {
            editor.draft.expiresAt = nil
            return
        }
        editor.draft.expiresAt = ISO8601DateFormatter().string(
            from: Date().addingTimeInterval(Double(days) * 86_400)
        )
    }

    private var folderOptions: [String] {
        var options = library.folders
        if !options.contains(editor.draft.project) {
            options.append(editor.draft.project)
            options.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        return options
    }

    private func metaColumn(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
