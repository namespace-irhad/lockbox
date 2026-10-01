import SwiftUI

struct EditorMetadataSection: View {
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore

    var body: some View {
        HStack(spacing: 10) {
            typePicker
            environmentPicker
            folderPicker
        }
        .controlSize(.small)
    }

    private var typePicker: some View {
        Picker("Type", selection: Binding(
            get: { editor.draft.secretType },
            set: { editor.draft.changeType(to: $0) }
        )) {
            ForEach(SecretType.all, id: \.self) { type in
                Text(type.singular).tag(type)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help("Type")
    }

    private var environmentPicker: some View {
        Picker("Environment", selection: $editor.draft.environment) {
            ForEach([Environment.development, .staging, .production], id: \.self) { environment in
                Label { Text(environment.label) } icon: { Image(nsImage: environment.menuDot) }
                    .tag(environment)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help("Environment")
    }

    private var folderPicker: some View {
        HStack(spacing: 2) {
            Picker("Folder", selection: $editor.draft.project) {
                ForEach(folderOptions, id: \.self) { folder in
                    Text(folder).tag(folder)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Folder")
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

    private var folderOptions: [String] {
        var options = library.folders
        if !options.contains(editor.draft.project) {
            options.append(editor.draft.project)
            options.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        return options
    }
}

struct EditorDetailRows: View {
    @ObservedObject var editor: EditorStore
    @State private var showingExpiryPicker = false
    @State private var pickedExpiry = Date()
    @State private var addingURL = false

    var body: some View {
        HStack(spacing: 12) {
            if addingURL || !editor.draft.url.isEmpty {
                urlRow
            } else {
                Button {
                    addingURL = true
                } label: {
                    Label("Add URL", systemImage: "link")
                }
                .buttonStyle(.borderless)
                .padding(.leading, 8)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("Expires")
                    .foregroundStyle(.secondary)
                expiryField
            }
            .fixedSize()
        }
    }

    private var urlRow: some View {
        detailRow("URL") {
            AdornedField {
                TextField("https://…", text: $editor.draft.url)
                    .font(.system(.body, design: .monospaced))
            } trailing: {
                if let target = openableURL {
                    FieldIconButton(systemName: "arrow.up.right.square", help: "Open URL") {
                        NSWorkspace.shared.open(target)
                    }
                }
            }
        }
    }

    private var expiryField: some View {
        AdornedField {
            Text(expiryLabel)
                .foregroundStyle(expiryTint)
                .frame(minWidth: 88, alignment: .leading)
        } trailing: {
            MoreMenu(systemName: "chevron.down", help: "Expires") {
                Button("Never") { setExpiry(days: nil) }
                Divider()
                Button("In 30 days") { setExpiry(days: 30) }
                Button("In 60 days") { setExpiry(days: 60) }
                Button("In 90 days") { setExpiry(days: 90) }
                Button("In 1 year") { setExpiry(days: 365) }
                Divider()
                Button("Custom Date…") { openExpiryPicker() }
            }
            .popover(isPresented: $showingExpiryPicker, arrowEdge: .bottom) {
                CalendarPicker(date: $pickedExpiry, minimum: Date())
                    .padding(12)
                    .onChange(of: pickedExpiry) { _, date in
                        setExpiry(on: date)
                    }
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

    private var expiryTint: Color {
        if let hint = ExpiryHint(expiresAt: editor.draft.expiresAt) {
            return hint.tint
        }
        return editor.draft.expiresAt == nil ? .secondary : .primary
    }

    private func openExpiryPicker() {
        let current = editor.draft.expiresAt.flatMap(DisplayDate.parse) ?? Date().addingTimeInterval(30 * .day)
        pickedExpiry = max(current, Date())
        showingExpiryPicker = true
    }

    private func setExpiry(on date: Date) {
        let calendar = Calendar.current
        let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        editor.draft.expiresAt = DisplayDate.iso8601(nextDay.addingTimeInterval(-1))
    }

    private func setExpiry(days: Int?) {
        guard let days else {
            editor.draft.expiresAt = nil
            return
        }
        editor.draft.expiresAt = DisplayDate.iso8601(
            Date().addingTimeInterval(Double(days) * .day)
        )
    }

    private func detailRow(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .frame(width: FieldLayout.nameColumnWidth, alignment: .leading)
            content()
                .frame(maxWidth: .infinity)
        }
    }
}
