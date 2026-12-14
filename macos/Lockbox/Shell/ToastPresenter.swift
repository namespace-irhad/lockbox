import AppKit
import SwiftUI

@MainActor
final class ToastPresenter {
    private static let bottomInset: CGFloat = 18
    private static let riseDistance: CGFloat = 10

    private weak var window: NSWindow?
    private var toastView: NSHostingView<CopyToastView>?

    init(window: NSWindow?) {
        self.window = window
    }

    func show(_ toast: ClipboardService.Toast?) {
        guard let toast, let window, window.isVisible, let contentView = window.contentView else {
            fadeOutCurrentToast()
            return
        }
        if let toastView, toastView.superview === contentView {
            toastView.rootView = CopyToastView(toast: toast)
        } else {
            fadeOutCurrentToast()
            toastView = makeToastView(toast, in: contentView)
        }
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: [toast.message, toast.clearNotice].compactMap { $0 }.joined(separator: ", ")]
        )
    }

    private func makeToastView(_ toast: ClipboardService.Toast, in contentView: NSView) -> NSHostingView<CopyToastView> {
        let hosting = NSHostingView(rootView: CopyToastView(toast: toast))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hosting)
        let rise = Motion.reduced ? 0 : Self.riseDistance
        let bottom = hosting.bottomAnchor.constraint(
            equalTo: contentView.bottomAnchor,
            constant: rise - Self.bottomInset
        )
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            bottom,
        ])
        hosting.alphaValue = 0
        contentView.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hosting.animator().alphaValue = 1
            bottom.animator().constant = -Self.bottomInset
        }
        return hosting
    }

    private func fadeOutCurrentToast() {
        guard let toastView else { return }
        self.toastView = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.fadeDuration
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
                .symbolEffect(.bounce, value: toast)
            Text(toast.message)
                .fontWeight(.medium)
                .contentTransition(.opacity)
            if let clearNotice = toast.clearNotice {
                Text(verbatim: "·")
                    .foregroundStyle(.tertiary)
                Text(clearNotice)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(Motion.fade, value: toast)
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
