import AppKit
import SwiftUI

/// Fades a copy toast in over the bottom of the window and out when replaced or cleared.
final class ToastPresenter {
    private weak var window: NSWindow?
    private var toastView: NSView?

    init(window: NSWindow?) {
        self.window = window
    }

    func show(_ toast: ClipboardService.Toast?) {
        if let toastView {
            self.toastView = nil
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                toastView.animator().alphaValue = 0
            }, completionHandler: {
                toastView.removeFromSuperview()
            })
        }
        guard let toast, let window, window.isVisible, let contentView = window.contentView
        else { return }
        let hosting = NSHostingView(rootView: CopyToastView(toast: toast))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
        ])
        hosting.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            hosting.animator().alphaValue = 1
        }
        toastView = hosting
    }
}
