import SwiftUI

extension View {
    func folderDropTarget(
        _ name: String,
        library: SecretLibraryStore,
        highlighted: Binding<String?>
    ) -> some View {
        dropDestination(for: String.self) { ids, _ in
            library.acceptDrop(ids: ids, into: name)
        } isTargeted: { over in
            if over {
                highlighted.wrappedValue = name
            } else if highlighted.wrappedValue == name {
                highlighted.wrappedValue = nil
            }
        }
    }
}
