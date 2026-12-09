import Carbon.HIToolbox
import SwiftUI

private struct EnvPasteInterceptor: ViewModifier {
    let mergeIfEnvLines: (String) -> Bool
    @State private var monitor: Any?
    @State private var windowAnchor = NSView()

    func body(content: Content) -> some View {
        content
            .background(HostedView(view: windowAnchor))
            .onAppear(perform: start)
            .onDisappear(perform: stop)
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isPasteIntoEditorField(event),
                  let text = NSPasteboard.general.string(forType: .string),
                  mergeIfEnvLines(text)
            else { return event }
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func isPasteIntoEditorField(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isLatinKey = key.unicodeScalars.allSatisfy(\.isASCII)
        guard modifiers == .command, isLatinKey ? key == "v" : event.keyCode == kVK_ANSI_V,
              let window = event.window, window === windowAnchor.window,
              let fieldEditor = window.firstResponder as? NSTextView, fieldEditor.isFieldEditor
        else { return false }
        return !(fieldEditor.delegate is NSSearchField)
    }
}

private struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView {
        view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    func interceptingEnvPaste(_ mergeIfEnvLines: @escaping (String) -> Bool) -> some View {
        modifier(EnvPasteInterceptor(mergeIfEnvLines: mergeIfEnvLines))
    }
}
