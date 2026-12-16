import SwiftUI

extension SecretLibraryStore {
    private static let spaceTints = [Theme.apiKey, Theme.token, Theme.sshKey, Theme.envFile, Theme.staging]

    func spaceTint(_ space: String) -> Color {
        Self.spaceTints[spaceIndex(space) % Self.spaceTints.count]
    }

    func spaceMenuDot(_ space: String) -> NSImage {
        NSImage.symbol("circle.fill", pointSize: 7, weight: .regular, color: NSColor(spaceTint(space))) ?? NSImage()
    }
}

struct SpacePicker: View {
    @ObservedObject var library: SecretLibraryStore
    @State private var hovering = false

    var body: some View {
        Menu {
            Picker("Space", selection: Binding(get: { library.space }, set: library.selectSpace)) {
                Label("All Spaces", systemImage: "square.stack")
                    .tag(String?.none)
                ForEach(library.spaces, id: \.self) { space in
                    Label { Text(space) } icon: { Image(nsImage: library.spaceMenuDot(space)) }
                        .tag(Optional(space))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Space…", action: library.promptNewSpace)
            if let space = library.space, !VaultLimits.defaultSpaces.contains(space) {
                Button("Rename Space…") {
                    library.renameSpace(space)
                }
                if library.canRemoveSpace(space) {
                    Button("Remove Space", role: .destructive) {
                        library.removeSpace(space)
                    }
                }
            }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(Text("Space"))
        .accessibilityValue(Text(title))
    }

    private var title: String {
        library.space ?? String(localized: "All Spaces")
    }

    private var label: some View {
        HStack(spacing: 8) {
            badge
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
        .animation(Motion.fade, value: library.space)
    }

    @ViewBuilder
    private var badge: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        if let space = library.space {
            shape
                .fill(library.spaceTint(space).gradient)
                .frame(width: 22, height: 22)
                .overlay(
                    Text(String(space.prefix(1)).uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                )
        } else {
            shape
                .fill(Color.secondary.opacity(0.18))
                .frame(width: 22, height: 22)
                .overlay(
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                )
        }
    }
}
