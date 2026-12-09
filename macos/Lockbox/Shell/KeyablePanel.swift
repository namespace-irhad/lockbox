import AppKit

final class KeyablePanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }

    convenience init(
        palette content: NSViewController,
        styleMask: NSWindow.StyleMask,
        collectionBehavior: NSWindow.CollectionBehavior
    ) {
        self.init(contentRect: .zero, styleMask: styleMask, backing: .buffered, defer: false)
        contentViewController = content
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        level = .floating
        self.collectionBehavior = collectionBehavior
        isReleasedWhenClosed = false
        layoutIfNeeded()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
