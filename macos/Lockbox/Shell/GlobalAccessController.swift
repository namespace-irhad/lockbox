import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

private final class GlobalHotKey {
    private static let signature: OSType = 0x4C42_5851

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
        let registered = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: Self.signature, id: 1),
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

@MainActor
final class GlobalAccessController: NSObject, NSWindowDelegate {
    private(set) static var shortcutIsTaken = false

    private let appState: AppState
    private let openWindow: () -> Void
    private var hotKey: GlobalHotKey?
    private var panel: KeyablePanel?
    private var unlockDismissed: (() -> Void)?
    private var unlockPasswordIsBeingTyped = false
    private var opensPaletteOnUnlock = false
    private var stageObserver: AnyCancellable?
    private var defaultsObserver: DefaultsChangeObserver?

    init(appState: AppState, openWindow: @escaping () -> Void) {
        self.appState = appState
        self.openWindow = openWindow
        super.init()
        applyPreference()
        stageObserver = appState.security.stageChanged
            .receive(on: DispatchQueue.main)
            .sink { [weak self] stage in
                self?.follow(stage)
            }
        defaultsObserver = DefaultsChangeObserver { [weak self] in
            self?.applyPreference()
        }
    }

    func presentUnlock(for requester: String? = nil, onDismiss: @escaping () -> Void = {}) {
        let security: SecurityStore = appState.security
        guard security.stage == .locked else { return }
        guard security.canUnlockWithBiometrics, !appState.isBusy else {
            showUnlockPanel(for: requester, onDismiss: onDismiss)
            return
        }
        security.unlockWithBiometrics(for: requester) { [weak self] error in
            if BiometricUnlock.isCancellation(error) {
                onDismiss()
            } else {
                self?.showUnlockPanel(for: requester, onDismiss: onDismiss)
            }
        }
    }

    func cancelUnlock() {
        opensPaletteOnUnlock = false
        unlockDismissed = nil
        appState.security.cancelBiometricUnlock()
        if !unlockPasswordIsBeingTyped {
            close()
        }
    }

    private func showUnlockPanel(for requester: String?, onDismiss: @escaping () -> Void) {
        close()
        appState.errorMessage = nil
        present(QuickUnlockView(
            appState: appState,
            security: appState.security,
            requester: requester,
            onPasswordChange: { [weak self] in self?.unlockPasswordIsBeingTyped = !$0.isEmpty },
            onDismiss: { [weak self] in self?.close() }
        ))
        unlockDismissed = onDismiss
    }

    private func follow(_ stage: VaultStage) {
        guard stage == .unlocked else {
            if unlockDismissed == nil {
                close()
            }
            return
        }
        let opensPalette = opensPaletteOnUnlock
        opensPaletteOnUnlock = false
        close()
        if opensPalette {
            show()
        }
    }

    private func applyPreference() {
        let enabled = UserDefaults.standard.bool(forKey: PreferenceKey.globalQuickAccessEnabled)
        if enabled, hotKey == nil {
            hotKey = GlobalHotKey { [weak self] in
                self?.toggle()
            }
        } else if !enabled, hotKey != nil {
            hotKey = nil
            close()
        }
        Self.shortcutIsTaken = enabled && hotKey == nil
    }

    private func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    private func show() {
        guard appState.security.stage == .unlocked else {
            presentUnlock { [weak self] in
                self?.opensPaletteOnUnlock = false
            }
            opensPaletteOnUnlock = appState.security.stage == .locked
            return
        }
        close()
        present(QuickAccessView(
            appState: appState,
            library: appState.library,
            onDismiss: { [weak self] in self?.close() },
            onOpen: { [weak self] id in self?.openInApp(id) }
        ))
    }

    private func present(_ content: some View) {
        let panel = KeyablePanel(
            palette: NSHostingController(rootView: content),
            styleMask: [.borderless, .nonactivatingPanel],
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        )
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        centerOnScreenUnderMouse(panel)
        panel.present()
        self.panel = panel
    }

    private func centerOnScreenUnderMouse(_ panel: KeyablePanel) {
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
        if let panel {
            panel.dismiss(animated: appState.security.stage == .unlocked) {
                panel.contentViewController = nil
            }
        }
        panel = nil
        unlockPasswordIsBeingTyped = false
        let dismissed = unlockDismissed
        unlockDismissed = nil
        if appState.security.stage != .unlocked {
            dismissed?()
        }
    }

    private func openInApp(_ id: String) {
        close()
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
