import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

private final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    let action: () -> Void

    init?(action: @escaping () -> Void) {
        self.action = action
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue().action()
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard status == noErr else { return nil }
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C42_5851), id: 1)
        let registered = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )
        guard registered == noErr else {
            RemoveEventHandler(handlerRef)
            handlerRef = nil
            return nil
        }
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }
}

private final class KeyablePanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

final class GlobalAccessController: NSObject, NSWindowDelegate {
    static let enabledKey = "globalQuickAccessEnabled"

    private let appState: AppState
    private let openWindow: () -> Void
    private var hotKey: GlobalHotKey?
    private var panel: KeyablePanel?
    private var stageCancellable: AnyCancellable?
    private var defaultsObserver: DefaultsChangeObserver?

    init(appState: AppState, openWindow: @escaping () -> Void) {
        self.appState = appState
        self.openWindow = openWindow
        super.init()
        apply()
        stageCancellable = appState.security.$stage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] stage in
                guard let self, let panel = self.panel, panel.isVisible,
                      stage == .unlocked else { return }
                panel.makeKeyAndOrderFront(nil)
            }
        defaultsObserver = DefaultsChangeObserver { [weak self] in
            self?.apply()
        }
    }

    private var enabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    private func apply() {
        if enabled, hotKey == nil {
            hotKey = GlobalHotKey { [weak self] in
                self?.toggle()
            }
        } else if !enabled, hotKey != nil {
            hotKey = nil
            close()
        }
    }

    private func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    private func show() {
        close()
        let panel = makePanel(content: QuickAccessView(
            appState: appState,
            library: appState.library,
            security: appState.security,
            onDismiss: { [weak self] in self?.close() },
            onOpen: { [weak self] id in self?.openInApp(id) },
            onOpenApp: { [weak self] in
                self?.close()
                NSApp.activate(ignoringOtherApps: true)
                self?.openWindow()
            }
        ))
        center(panel)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private func makePanel(content: some View) -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = NSHostingController(rootView: content)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        panel.layoutIfNeeded()
        return panel
    }

    private func center(_ panel: KeyablePanel) {
        let screen = NSScreen.screens.first {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        } ?? NSScreen.main
        guard let screen else { return }
        panel.setFrameOrigin(NSPoint(
            x: screen.frame.midX - panel.frame.width / 2,
            y: screen.frame.midY + screen.frame.height * 0.12
        ))
    }

    private func close() {
        panel?.orderOut(nil)
        panel?.contentViewController = nil
        panel = nil
    }

    private func openInApp(_ id: String) {
        close()
        NSApp.activate(ignoringOtherApps: true)
        openWindow()
        appState.revealAndSelect(id)
    }

    func windowDidResignKey(_ notification: Notification) {
        if appState.security.stage == .locked, appState.isBusy {
            return
        }
        close()
    }
}

private struct QuickAccessView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    @ObservedObject var security: SecurityStore
    let onDismiss: () -> Void
    let onOpen: (String) -> Void
    let onOpenApp: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        library.quickMatches(query)
    }

    var body: some View {
        Group {
            if security.stage == .unlocked {
                palette
            } else {
                lockedContent
            }
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
        .onExitCommand(perform: onDismiss)
        .onChange(of: security.stage) { _, stage in
            if stage == .unlocked {
                DispatchQueue.main.async { focused = true }
            }
        }
    }

    private var lockedContent: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text("Lockbox is locked.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                if security.hasDeviceKey, BiometricUnlock.isEnrolled {
                    Button("Unlock with Touch ID") {
                        security.unlockWithBiometrics()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Button("Open Lockbox", action: onOpenApp)
                    .controlSize(.small)
            }
        }
        .padding(24)
        .onAppear {
            if security.hasDeviceKey, BiometricUnlock.isEnrolled {
                security.unlockWithBiometrics()
            }
        }
    }

    private var palette: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Search secrets…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        if press.modifiers.contains(.command) {
                            openHighlighted()
                        } else {
                            copyHighlighted()
                        }
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(matches.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
            }
            .padding(14)

            if matches.isEmpty {
                Divider()
                Text("No results")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                Divider()
                VStack(spacing: 2) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, secret in
                        PaletteRow(secret: secret, isHighlighted: index == highlighted)
                            .onTapGesture {
                                appState.copyPrimary(id: secret.id)
                                onDismiss()
                            }
                    }
                }
                .padding(8)
                Divider()
                HStack(spacing: 14) {
                    hint("↩", label: "Copy")
                    hint("⌘↩", label: "Open in Lockbox")
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in
            highlighted = 0
        }
    }

    private func hint(_ key: String, label: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced())
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color(nsColor: .quaternarySystemFill))
                )
            Text(label)
                .font(.caption)
        }
        .foregroundStyle(.secondary)
    }

    private func copyHighlighted() {
        guard matches.indices.contains(highlighted) else { return }
        appState.copyPrimary(id: matches[highlighted].id)
        onDismiss()
    }

    private func openHighlighted() {
        guard matches.indices.contains(highlighted) else { return }
        onOpen(matches[highlighted].id)
    }
}
