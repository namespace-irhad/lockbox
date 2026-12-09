import AppKit
import SwiftUI

@MainActor
final class ToastPresenter {
    private weak var window: NSWindow?
    private var toastView: NSView?

    init(window: NSWindow?) {
        self.window = window
    }

    func show(_ toast: ClipboardService.Toast?) {
        fadeOutCurrentToast()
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
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: [toast.message, toast.clearNotice].compactMap { $0 }.joined(separator: ", ")]
        )
    }

    private func fadeOutCurrentToast() {
        guard let toastView else { return }
        self.toastView = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            toastView.animator().alphaValue = 0
        }, completionHandler: {
            toastView.removeFromSuperview()
        })
    }
}

private extension ClipboardService.Toast {
    var message: String {
        if let label, !label.isEmpty {
            return String(localized: "\(label) copied")
        }
        return String(localized: "Copied")
    }

    var clearNotice: String? {
        clearSeconds > 0 ? String(localized: "Clears in \(clearSeconds)s") : nil
    }
}

private struct CopyToastView: View {
    let toast: ClipboardService.Toast

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
            Text(toast.message)
                .fontWeight(.medium)
            if let clearNotice = toast.clearNotice {
                Text(verbatim: "·")
                    .foregroundStyle(.tertiary)
                Text(clearNotice)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }
}
