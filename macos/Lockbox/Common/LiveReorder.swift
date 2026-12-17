import AppKit
import SwiftUI

struct ReorderDrag<ID: Hashable>: Equatable {
    let id: ID
    var translation: CGFloat
}

final class RowHeights<ID: Hashable> {
    private var values: [ID: CGFloat] = [:]

    subscript(id: ID) -> CGFloat? {
        values[id]
    }

    func heights(of ids: [ID], fallback: CGFloat) -> [CGFloat] {
        ids.map { values[$0] ?? fallback }
    }

    fileprivate func set(_ height: CGFloat, for id: ID) {
        values[id] = height
    }
}

extension View {
    func measuringHeight<ID: Hashable>(_ id: ID, into heights: RowHeights<ID>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.set($0, for: id) }
    }

    func clickOrDrag(
        enabled: Bool,
        click: @escaping () -> Void = {},
        drag: @escaping (DragGesture.Value) -> Void,
        drop: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        modifier(ClickOrDrag(enabled: enabled, click: click, drag: drag, drop: drop, cancel: cancel))
    }

    func liftedRow(_ lifted: Bool, outset: EdgeInsets) -> some View {
        modifier(LiftedRow(lifted: lifted, outset: outset))
    }

    func selectableRow(selected: Bool, emphasized: Bool, select: @escaping () -> Void) -> some View {
        modifier(SelectableRow(selected: selected, emphasized: emphasized, select: select))
    }
}

private struct ClickOrDrag: ViewModifier {
    private static let startDistance: CGFloat = 4
    private static let escapeKeyCode: UInt16 = 53

    let enabled: Bool
    let click: () -> Void
    let drag: (DragGesture.Value) -> Void
    let drop: () -> Void
    let cancel: () -> Void
    @State private var phase = Phase.pressed
    @State private var escapeMonitor: Any?

    private enum Phase {
        case pressed
        case dragging
        case cancelled
    }

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged(changed)
                    .onEnded { _ in ended() }
            )
            .onDisappear(perform: stopWatchingEscape)
    }

    private func changed(_ value: DragGesture.Value) {
        switch phase {
        case .cancelled:
            return
        case .dragging:
            drag(value)
        case .pressed:
            let distance = hypot(value.translation.width, value.translation.height)
            guard enabled, distance >= Self.startDistance else { return }
            phase = .dragging
            watchEscape()
            drag(value)
        }
    }

    private func ended() {
        stopWatchingEscape()
        let ending = phase
        phase = .pressed
        switch ending {
        case .pressed: click()
        case .dragging: drop()
        case .cancelled: break
        }
    }

    private func watchEscape() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == Self.escapeKeyCode else { return event }
            MainActor.assumeIsolated {
                phase = .cancelled
                stopWatchingEscape()
                cancel()
            }
            return nil
        }
    }

    private func stopWatchingEscape() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }
}

private struct LiftedRow: ViewModifier {
    let lifted: Bool
    let outset: EdgeInsets

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.background)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .strokeBorder(Color.primary.opacity(0.1))
                    }
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
                    .padding(EdgeInsets(
                        top: -outset.top,
                        leading: -outset.leading,
                        bottom: -outset.bottom,
                        trailing: -outset.trailing
                    ))
                    .opacity(lifted ? 1 : 0)
            }
            .scaleEffect(lifted ? 1.01 : 1)
            .animation(Motion.snap, value: lifted)
    }
}

private struct SelectableRow: ViewModifier {
    let selected: Bool
    let emphasized: Bool
    let select: () -> Void
    @State private var hovering = false

    private var fill: Color {
        guard selected else { return Color.primary.opacity(hovering ? 0.06 : 0) }
        return Color(nsColor: emphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
    }

    func body(content: Content) -> some View {
        let prominent = selected && emphasized
        content
            .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .environment(\.backgroundProminence, prominent ? .increased : .standard)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(fill)
                    .padding(.horizontal, -5)
                    .padding(.vertical, -2)
                    .animation(Motion.fade, value: hovering)
            )
            .onHover { hovering = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(.default, select)
    }
}
