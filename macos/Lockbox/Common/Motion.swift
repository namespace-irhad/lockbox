import AppKit
import SwiftUI

enum Motion {
    static let fadeDuration = 0.15
    static let exitDuration = 0.1

    static var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static let fade = Animation.easeOut(duration: fadeDuration)

    static var snap: Animation {
        reduced ? fade : .snappy(duration: 0.25)
    }

    static var pop: Animation {
        reduced ? fade : .spring(duration: 0.3, bounce: 0.15)
    }
}

extension View {
    func revealWipe(trigger: Int) -> some View {
        keyframeAnimator(initialValue: 1.0, trigger: trigger) { content, progress in
            content.overlay { RevealCover(progress: progress) }
        } keyframes: { _ in
            KeyframeTrack {
                MoveKeyframe(0.0)
                CubicKeyframe(1.0, duration: 0.3)
            }
        }
    }
}

private struct RevealCover: View {
    private static let edge: CGFloat = 28
    let progress: Double

    var body: some View {
        let background = Color(nsColor: .textBackgroundColor)
        GeometryReader { geometry in
            let travel = geometry.size.width + Self.edge
            HStack(spacing: 0) {
                LinearGradient(colors: [background.opacity(0), background], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.edge)
                background
            }
            .frame(width: travel)
            .offset(x: travel * progress - Self.edge)
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

extension AnyTransition {
    static var rise: AnyTransition {
        Motion.reduced ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}
