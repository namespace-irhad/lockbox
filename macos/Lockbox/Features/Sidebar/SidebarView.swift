import SwiftUI

struct SidebarView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    @ObservedObject var folderTargets: FolderDropTargets
    @State private var drag: ReorderDrag<String>?
    @State private var heights = RowHeights<String>()
    @FocusState private var focused: Bool
    @SwiftUI.Environment(\.controlActiveState) private var controlActiveState

    private var emphasized: Bool {
        focused && controlActiveState == .key
    }

    private var shownTypes: [SecretType] {
        SecretType.allCases.filter { library.count(for: .type($0)) > 0 }
    }

    var body: some View {
        let folders = library.folders
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Library")
                row(.all, title: Text("All Secrets"), systemImage: "tray.full")
                row(.favorites, title: Text("Favorites"), systemImage: "star")
                if library.count(for: .expiring) > 0 {
                    row(.expiring, title: Text("Expiring Soon"), systemImage: "clock.badge.exclamationmark", tint: Theme.staging)
                }
                sectionHeader("Types")
                ForEach(shownTypes, id: \.self) { type in
                    row(.type(type), title: Text(type.label), systemImage: type.symbol, tint: type.tint)
                }
                sectionHeader("Folders")
                ForEach(Array(folders.enumerated()), id: \.element) { index, folder in
                    folderRow(folder, index: index, in: folders)
                }
                newFolderButton
                Spacer(minLength: 14)
                if library.count(for: .archive) > 0 {
                    row(.archive, title: Text("Archive"), systemImage: "archivebox")
                }
                row(.trash, title: Text("Trash"), systemImage: "trash")
                    .contextMenu {
                        Button("Empty Trash…", role: .destructive) {
                            appState.emptyTrash()
                        }
                        .disabled(library.visibleTrashIds.isEmpty)
                    }
            }
            .padding(.horizontal, 15)
            .padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Sidebar"))
            .accessibilityIdentifier("sidebar")
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { selectNeighbour(by: -1, folders: folders) }
        .onKeyPress(.downArrow) { selectNeighbour(by: 1, folders: folders) }
        .onChange(of: folders) { _, folders in
            if let id = drag?.id, !folders.contains(id) {
                drag = nil
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            SpacePicker(library: library)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 6)
        }
        .animation(Motion.snap, value: library.space)
        .animation(Motion.snap, value: folders)
        .contextMenu {
            Button("New Folder…") {
                library.promptNewFolder()
            }
            if library.hasManualFolderOrder {
                Button("Sort Folders A–Z", action: library.resetFolderOrder)
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ filter: SidebarFilter, title: Text, systemImage: String, tint: Color? = nil) -> some View {
        rowLabel(filter, title: title, systemImage: systemImage, tint: tint)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .onTapGesture { select(filter) }
    }

    private func rowLabel(_ filter: SidebarFilter, title: Text, systemImage: String, tint: Color?) -> some View {
        let count = library.count(for: filter)
        let iconTint = tint ?? (controlActiveState == .key ? Color.accentColor : Color.secondary)
        return HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(EmphasisStyle(standard: iconTint, emphasized: Color.white))
                .frame(width: 20)
                .contentTransition(.symbolEffect(.replace))
            title
                .lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                Text(verbatim: "\(count)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(EmphasisStyle(standard: Color.secondary, emphasized: Color.white.opacity(0.85)))
            }
        }
        .padding(.vertical, 5)
        .selectableRow(selected: library.filter == filter, emphasized: emphasized) {
            select(filter)
        }
    }

    private func folderRow(_ folder: String, index: Int, in folders: [String]) -> some View {
        let targeted = folderTargets.highlighted == folder
        let reorderable = folders.count > 1
        return rowLabel(.folder(folder), title: Text(folder), systemImage: targeted ? "folder.fill" : "folder", tint: nil)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(targeted ? 0.18 : 0))
                    .padding(.horizontal, -5)
                    .padding(.vertical, -2)
                    .animation(Motion.fade, value: targeted)
            )
            .accessibilityActions {
                if reorderable {
                    Button("Move Up") { moveFolder(folder, from: index, to: index - 1, in: folders) }
                    Button("Move Down") { moveFolder(folder, from: index, to: index + 1, in: folders) }
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .clickOrDrag(
                enabled: reorderable,
                click: { select(.folder(folder)) },
                drag: { drag = ReorderDrag(id: folder, translation: $0.translation.height) },
                drop: { dropFolder(in: folders) },
                cancel: { withAnimation(Motion.snap) { drag = nil } }
            )
            .folderDropTarget(folder, in: folderTargets)
            .measuringHeight(folder, into: heights)
            .liftedRow(drag?.id == folder, outset: EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5))
            .offset(y: rowOffset(index, in: folders))
            .animation(drag?.id == folder ? nil : Motion.snap, value: rowOffset(index, in: folders))
            .zIndex(drag?.id == folder ? 1 : 0)
            .contextMenu { folderMenu(folder) }
    }

    @ViewBuilder
    private func folderMenu(_ folder: String) -> some View {
        NewSecretMenuItems(appState: appState, folder: folder)
        Divider()
        if library.hasManualFolderOrder {
            Button("Sort Folders A–Z", action: library.resetFolderOrder)
            Divider()
        }
        Button("Rename…") {
            if let name = MacAlerts.promptText(
                title: String(localized: "Rename “\(folder)”"),
                message: String(localized: "Secrets in this folder will move to the new name."),
                initial: folder
            ) {
                library.renameFolder(folder, to: name)
            }
        }
        if library.count(for: .folder(folder)) == 0 {
            Button("Remove Folder", role: .destructive) {
                library.removeEmptyFolder(folder)
            }
        }
    }

    private var newFolderButton: some View {
        Button {
            library.promptNewFolder()
        } label: {
            Label("New Folder…", systemImage: "plus")
                .foregroundStyle(.secondary)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func select(_ filter: SidebarFilter) {
        focused = true
        library.filter = filter
    }

    private func selectNeighbour(by step: Int, folders: [String]) -> KeyPress.Result {
        var filters: [SidebarFilter] = [.all, .favorites]
        if library.count(for: .expiring) > 0 {
            filters.append(.expiring)
        }
        filters += shownTypes.map { .type($0) } + folders.map { .folder($0) }
        if library.count(for: .archive) > 0 {
            filters.append(.archive)
        }
        filters.append(.trash)
        guard let current = filters.firstIndex(of: library.filter), filters.indices.contains(current + step) else {
            return .handled
        }
        select(filters[current + step])
        return .handled
    }

    private func dropIndex(in folders: [String]) -> (from: Int, to: Int)? {
        guard let drag, let from = folders.firstIndex(of: drag.id) else { return nil }
        let rowHeights = heights.heights(of: folders, fallback: heights[drag.id] ?? 0)
        return (from, Reorder.dropIndex(moving: from, by: drag.translation, heights: rowHeights, spacing: 0))
    }

    private func rowOffset(_ index: Int, in folders: [String]) -> CGFloat {
        guard let drag, let move = dropIndex(in: folders) else { return 0 }
        if index == move.from { return drag.translation }
        return Reorder.offset(of: index, moving: move.from, to: move.to, gap: heights[drag.id] ?? 0)
    }

    private func dropFolder(in folders: [String]) {
        guard let drag else { return }
        let move = dropIndex(in: folders)
        withAnimation(Motion.snap) {
            if let move {
                moveFolder(drag.id, from: move.from, to: move.to, in: folders)
            }
            self.drag = nil
        }
    }

    private func moveFolder(_ folder: String, from: Int, to: Int, in folders: [String]) {
        let rows = folders.map { ReorderRow.item($0, group: "") }
        guard rows.indices.contains(to), case .beside(let anchor, let after) = Reorder.drop(moving: from, to: .slot(to), in: rows)
        else { return }
        withAnimation(Motion.snap) {
            library.moveFolder(folder, beside: anchor, after: after)
        }
    }
}
