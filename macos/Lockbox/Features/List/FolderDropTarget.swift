import SwiftUI

@MainActor
final class FolderDropTargets: ObservableObject {
    @Published private(set) var highlighted: String?
    private var frames: [String: CGRect] = [:]

    func folder(at point: CGPoint) -> String? {
        frames.first { $0.value.contains(point) }?.key
    }

    func highlight(_ folder: String?) {
        if highlighted != folder {
            highlighted = folder
        }
    }

    fileprivate func setFrame(_ frame: CGRect?, for folder: String) {
        frames[folder] = frame
    }
}

extension View {
    func folderDropTarget(_ folder: String, in targets: FolderDropTargets) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { targets.setFrame($0, for: folder) }
            .onDisappear { targets.setFrame(nil, for: folder) }
    }
}
