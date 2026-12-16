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
        isMovableByWindowBackground = true
        level = .floating
        self.collectionBehavior = collectionBehavior
        isReleasedWhenClosed = false
        layoutIfNeeded()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    func present() {
        let rest = frame
        alphaValue = 0
        if !Motion.reduced {
            setFrameOrigin(NSPoint(x: rest.minX, y: rest.minY - 6))
        }
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            animator().setFrameOrigin(rest.origin)
        }
    }

    func dismiss(animated: Bool, then finish: @escaping () -> Void = {}) {
        delegate = nil
        onCancel = nil
        guard animated else {
            orderOut(nil)
            finish()
            return
        }
        ignoresMouseEvents = true
        Self.fadingOut.insert(self)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.exitDuration
            animator().alphaValue = 0
        }, completionHandler: {
            Self.fadingOut.remove(self)
            self.orderOut(nil)
            finish()
        })
    }

    private static var fadingOut: Set<KeyablePanel> = []

    static func hideFadingPanels() {
        fadingOut.forEach { $0.orderOut(nil) }
    }
}
