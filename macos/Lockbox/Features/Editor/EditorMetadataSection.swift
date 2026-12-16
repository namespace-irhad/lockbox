import SwiftUI

struct EditorMetadataSection: View {
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore

    var body: some View {
        HStack(spacing: 10) {
            typePicker
            environmentPicker
            spacePicker
            folderPicker
        }
        .controlSize(.small)
    }

    private var spacePicker: some View {
        Picker("Space", selection: $editor.draft.space) {
            ForEach(LibraryNames.including(editor.draft.space, in: library.spaces), id: \.self) { space in
                Label { Text(space) } icon: { Image(nsImage: library.spaceMenuDot(space)) }
                    .tag(space)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help("Space")
    }

    private var typePicker: some View {
        Picker("Type", selection: Binding(
            get: { editor.draft.secretType },
            set: { editor.changeType(to: $0) }
        )) {
            ForEach(SecretType.allCases, id: \.self) { type in
                SecretTypeMenuLabel(type: type).tag(type)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help("Type")
    }

    private var environmentPicker: some View {
        Picker("Environment", selection: $editor.draft.environment) {
            ForEach(Environment.allCases, id: \.self) { environment in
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
            Picker("Folder", selection: $editor.draft.folder) {
                ForEach(LibraryNames.sorted([editor.draft.folder] + library.folders(inSpace: editor.draft.space)), id: \.self) { folder in
                    Text(folder).tag(folder)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Folder")
            FieldIconButton(systemName: "plus", help: "New Folder…") {
                if let name = MacAlerts.promptNewFolder(),
                   let folder = library.addFolder(name, inSpace: editor.draft.space)
                {
                    editor.draft.folder = folder
                }
            }
        }
    }
}
