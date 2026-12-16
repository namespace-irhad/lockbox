import SwiftUI

struct EditorDetailRows: View {
    private static let expiryPresets: [(title: LocalizedStringKey, days: Int)] = [
        ("In 30 days", 30),
        ("In 60 days", 60),
        ("In 90 days", 90),
        ("In 1 year", 365),
    ]
    private static let defaultCustomExpiryDays = 30

    @ObservedObject var editor: EditorStore
    @State private var showingExpiryPicker = false
    @State private var pickedExpiry = Date()
    @State private var addingURL = false
    @FocusState private var urlFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            if addingURL || !editor.draft.url.isEmpty {
                urlRow
                    .transition(.opacity)
            } else {
                Button {
                    withAnimation(Motion.fade) {
                        addingURL = true
                    }
                    DispatchQueue.main.async { urlFocused = true }
                } label: {
                    Label("Add URL", systemImage: "link")
                }
                .buttonStyle(.borderless)
                .padding(.leading, 8)
                .transition(.opacity)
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
        HStack(spacing: 8) {
            Text("URL")
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .frame(width: FieldLayout.nameColumnWidth, alignment: .leading)
            AdornedField {
                TextField("URL", text: $editor.draft.url, prompt: Text(verbatim: "https://…"))
                    .font(.system(.body, design: .monospaced))
                    .focused($urlFocused)
            } trailing: {
                if let target = openableURL {
                    FieldIconButton(systemName: "arrow.up.right.square", help: "Open URL") {
                        NSWorkspace.shared.open(target)
                    }
                    .transition(.pop)
                }
            }
            .animation(Motion.pop, value: openableURL != nil)
            .frame(maxWidth: .infinity)
        }
    }

    private var expiryField: some View {
        AdornedField {
            Text(expiryLabel)
                .foregroundStyle(expiryTint)
                .frame(minWidth: 88, alignment: .leading)
        } trailing: {
            MoreMenu(systemName: "chevron.down", help: "Expires") {
                Button("Never") { editor.draft.expiresAt = nil }
                Divider()
                ForEach(Self.expiryPresets, id: \.days) { preset in
                    Button(preset.title) { setExpiry(daysFromNow: preset.days) }
                }
                Divider()
                Button("Custom Date…") { openExpiryPicker() }
            }
            .popover(isPresented: $showingExpiryPicker, arrowEdge: .bottom) {
                CalendarPicker(date: $pickedExpiry, minimum: Date())
                    .padding(12)
                    .onChange(of: pickedExpiry) { _, date in
                        setExpiry(endOfDay: date)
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
        let fallback = Date().addingTimeInterval(TimeInterval(Self.defaultCustomExpiryDays) * .day)
        let current = editor.draft.expiresAt.flatMap(DisplayDate.parse) ?? fallback
        pickedExpiry = max(current, Date())
        showingExpiryPicker = true
    }

    private func setExpiry(endOfDay date: Date) {
        let calendar = Calendar.current
        let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        editor.draft.expiresAt = DisplayDate.iso8601(nextDay.addingTimeInterval(-1))
    }

    private func setExpiry(daysFromNow days: Int) {
        editor.draft.expiresAt = DisplayDate.iso8601(Date().addingTimeInterval(TimeInterval(days) * .day))
    }
}
