import SwiftUI

enum DropMode {
    case reorder
    case into
}

enum DropPlacement {
    case before
    case after
    case into
}

@MainActor
enum DragPayload {
    static var current: String?

    static func folder(_ name: String) -> String {
        "folder:" + name
    }

    static func folderName(_ payload: String) -> String? {
        payload.hasPrefix("folder:") ? String(payload.dropFirst("folder:".count)) : nil
    }
}

extension View {
    func dragPayload(_ payload: String) -> some View {
        draggable({
            DragPayload.current = payload
            return payload
        }())
    }

    func dropTarget(
        mode: @escaping (String) -> DropMode?,
        intoTargeted: @escaping (Bool) -> Void = { _ in },
        perform: @escaping (String, DropPlacement) -> Void
    ) -> some View {
        modifier(DropTarget(mode: mode, intoTargeted: intoTargeted, perform: perform))
    }
}

private struct DropTarget: ViewModifier {
    let mode: (String) -> DropMode?
    let intoTargeted: (Bool) -> Void
    let perform: (String, DropPlacement) -> Void
    @State private var placement: DropPlacement?
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size.height, initial: true) { height = $1 }
                }
            }
            .overlay(alignment: placement == .after ? .bottom : .top) {
                if placement == .before || placement == .after {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .padding(.horizontal, -4)
                        .offset(y: placement == .after ? 4 : -4)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.text], delegate: PayloadDropDelegate(
                mode: mode,
                height: height,
                placement: $placement,
                intoTargeted: intoTargeted,
                perform: perform
            ))
    }
}

private struct PayloadDropDelegate: DropDelegate {
    let mode: (String) -> DropMode?
    let height: CGFloat
    @Binding var placement: DropPlacement?
    let intoTargeted: (Bool) -> Void
    let perform: (String, DropPlacement) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        DragPayload.current.flatMap(mode) != nil && info.hasItemsConforming(to: [.text])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let payload = DragPayload.current, let mode = mode(payload) else { return nil }
        let next: DropPlacement = switch mode {
        case .into: .into
        case .reorder: info.location.y > height / 2 ? .after : .before
        }
        if next != placement {
            placement = next
            intoTargeted(next == .into)
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        placement = nil
        intoTargeted(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        let dropped = placement
        placement = nil
        intoTargeted(false)
        guard let dropped,
              let payload = DragPayload.current,
              let provider = info.itemProviders(for: [.text]).first
        else { return false }
        DragPayload.current = nil
        _ = provider.loadObject(ofClass: String.self) { dragged, _ in
            guard dragged == payload else { return }
            Task { @MainActor in
                perform(payload, dropped)
            }
        }
        return true
    }
}
