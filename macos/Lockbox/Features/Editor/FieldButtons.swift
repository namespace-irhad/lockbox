import SwiftUI

struct CountdownRing: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color(nsColor: .quaternaryLabelColor), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

struct AdornedField<Field: View, Trailing: View>: View {
    @ViewBuilder var field: () -> Field
    @ViewBuilder var trailing: () -> Trailing
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            field()
                .textFieldStyle(.plain)
                .focused($focused)
                .padding(.leading, 8)
                .padding(.trailing, 4)
                .padding(.vertical, 5)
            trailing()
                .padding(.trailing, 4)
        }
        .bezel(cornerRadius: 6, focused: focused)
    }
}

struct MoreMenu<Content: View>: View {
    var systemName = "ellipsis"
    var iconSize: CGFloat = 11
    var side: CGFloat = 22
    var help: LocalizedStringKey = "More"
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .iconHover()
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

struct RevealToggleButton: View {
    let name: String
    let revealed: Bool
    let action: () -> Void

    var body: some View {
        FieldIconButton(
            systemName: revealed ? "eye.slash" : "eye",
            help: revealed ? "Hide \(name)" : "Show \(name)",
            action: action
        )
    }
}

struct CopyIconButton: View {
    @ObservedObject var clipboard: ClipboardService
    let mark: ClipboardService.Mark
    var help: LocalizedStringKey = "Copy"
    var showsClearCountdown = true
    let action: () -> Void

    var body: some View {
        let countdown = showsClearCountdown ? clipboard.countdown(for: mark) : nil
        ZStack {
            if let countdown {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(countdown.clearsAt.timeIntervalSince(context.date), 0)
                    FieldIconButton(
                        systemName: "checkmark",
                        help: help,
                        ring: remaining / countdown.total,
                        action: action
                    )
                    .accessibilityValue(Text("Clears in \(Int(remaining.rounded(.up)))s"))
                }
                .transition(.pop)
            } else {
                FieldIconButton(
                    systemName: clipboard.justCopied(mark) ? "checkmark" : "square.on.square",
                    help: help,
                    action: action
                )
                .transition(.pop)
            }
        }
        .animation(Motion.pop, value: countdown != nil)
    }
}

struct FieldIconButton: View {
    let systemName: String
    let help: LocalizedStringKey
    var ring: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if let ring {
                    CountdownRing(fraction: ring, tint: .accentColor)
                }
                Image(systemName: systemName)
                    .font(ring == nil ? .system(size: 12, weight: .medium) : .system(size: 7, weight: .bold))
                    .symbolRenderingMode(.monochrome)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(Motion.fade, value: systemName)
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle())
        .help(help)
        .accessibilityLabel(Text(help))
        .keepsArrowCursorOverTextEditors()
    }
}

struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.iconHover(pressed: configuration.isPressed)
    }
}

private struct IconHover: ViewModifier {
    let pressed: Bool
    @State private var hovering = false
    @SwiftUI.Environment(\.isEnabled) private var isEnabled
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let highlighted = isEnabled && (hovering || pressed)
        content
            .foregroundStyle(highlighted ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(!isEnabled ? 0 : pressed ? 0.14 : hovering ? 0.08 : 0))
            )
            .scaleEffect(pressed && !reduceMotion ? 0.9 : 1)
            .animation(Motion.fade, value: hovering)
            .animation(pressed ? nil : Motion.fade, value: pressed)
            .onHover { hovering = $0 }
    }
}

extension View {
    func iconHover(pressed: Bool = false) -> some View {
        modifier(IconHover(pressed: pressed))
    }
}

private extension View {
    func keepsArrowCursorOverTextEditors() -> some View {
        onContinuousHover { phase in
            if case .active = phase { NSCursor.arrow.set() }
        }
    }
}
