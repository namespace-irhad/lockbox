import AppKit
import SwiftUI

final class WorkspaceSplitController: NSSplitViewController {
    init(appState: AppState) {
        super.init(nibName: nil, bundle: nil)

        let folderTargets = FolderDropTargets()
        let sidebar = NSSplitViewItem(
            sidebarWithViewController: Self.hosting(
                SidebarView(appState: appState, library: appState.library, folderTargets: folderTargets)
            )
        )
        sidebar.minimumThickness = 184
        sidebar.maximumThickness = 240
        sidebar.holdingPriority = .defaultHigh

        let list = NSSplitViewItem(
            contentListWithViewController: Self.hosting(
                SecretListView(
                    appState: appState,
                    library: appState.library,
                    editor: appState.editor,
                    folderTargets: folderTargets
                )
            )
        )
        list.minimumThickness = 220
        list.maximumThickness = 360

        let editor = NSSplitViewItem(
            viewController: Self.hosting(
                SecretEditorView(
                    appState: appState,
                    editor: appState.editor,
                    library: appState.library,
                    clipboard: appState.clipboard
                )
            )
        )
        editor.minimumThickness = 360

        addSplitViewItem(sidebar)
        addSplitViewItem(list)
        addSplitViewItem(editor)
        splitView.dividerStyle = .thin
        splitView.isVertical = true
    }

    private static func hosting<Content: View>(_ view: Content) -> NSHostingController<Content> {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        return controller
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(toggleSidebar(_:)), let menuItem = item as? NSMenuItem {
            menuItem.title = splitViewItems.first?.isCollapsed == true
                ? String(localized: "Show Sidebar")
                : String(localized: "Hide Sidebar")
        }
        return super.validateUserInterfaceItem(item)
    }
}
