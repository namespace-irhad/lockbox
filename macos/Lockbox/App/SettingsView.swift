import AppKit
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    static let defaultsKey = "appearanceMode"

    var label: String {
        switch self {
        case .system: return String(localized: "System")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        }
    }

    private var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func apply() {
        NSApp.appearance = appearance
    }

    static var saved: AppearanceMode {
        UserDefaults.standard.string(forKey: defaultsKey)
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }
}

enum DockVisibility {
    static let hiddenKey = "dockIconHidden"

    static var hidden: Bool {
        UserDefaults.standard.bool(forKey: hiddenKey)
    }

    static func apply() {
        let target: NSApplication.ActivationPolicy = hidden ? .accessory : .regular
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
            if !hidden {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}

enum SettingsAction {
    case changePassword
    case regenerateRecovery
}

struct GeneralSettingsView: View {
    @AppStorage(AppearanceMode.defaultsKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(StatusItemController.enabledKey) private var menuBarEnabled = true
    @AppStorage(GlobalAccessController.enabledKey) private var globalAccessEnabled = true
    @AppStorage(DockVisibility.hiddenKey) private var dockHiddenRaw = false

    private var dockHidden: Binding<Bool> {
        Binding(
            get: { dockHiddenRaw },
            set: { hidden in
                dockHiddenRaw = hidden
                if hidden {
                    menuBarEnabled = true
                }
                DockVisibility.apply()
            }
        )
    }

    private var appearance: Binding<AppearanceMode> {
        Binding(
            get: { AppearanceMode(rawValue: appearanceRaw) ?? .system },
            set: { mode in
                appearanceRaw = mode.rawValue
                mode.apply()
            }
        )
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Show menu bar icon", isOn: $menuBarEnabled)
                    .disabled(dockHiddenRaw)
                Toggle("Hide Dock icon (menu bar only)", isOn: dockHidden)
                Toggle("Global quick access (⇧⌘Space)", isOn: $globalAccessEnabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SecuritySettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    var onAction: (SettingsAction) -> Void
    @AppStorage(AutoLockController.timeoutKey) private var autoLockSeconds = AutoLockController.defaultTimeout
    @AppStorage(ClipboardService.clearSecondsKey) private var clipboardClearSeconds =
        ClipboardService.defaultClearSeconds

    private var touchID: Binding<Bool> {
        Binding(
            get: { security.hasDeviceKey && BiometricUnlock.isEnrolled },
            set: { enabled in
                if enabled {
                    security.enrollBiometrics()
                } else {
                    security.disableBiometrics()
                }
            }
        )
    }

    var body: some View {
        Form {
            Section("Security") {
                Picker("Auto-lock after", selection: $autoLockSeconds) {
                    Text("Never").tag(0)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                }
                Picker("Clear clipboard after", selection: $clipboardClearSeconds) {
                    Text("10 seconds").tag(10)
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("90 seconds").tag(90)
                    Text("Never").tag(0)
                }
                if security.stage == .unlocked {
                    if BiometricUnlock.isAvailable {
                        Toggle("Unlock with Touch ID", isOn: touchID)
                    }
                    Button("Change Master Password…") {
                        onAction(.changePassword)
                    }
                    Button(security.hasRecovery ? String(localized: "Regenerate Recovery Key…") : String(localized: "Generate Recovery Key…")) {
                        onAction(.regenerateRecovery)
                    }
                } else {
                    Text("Unlock the vault to change security settings.")
                        .foregroundStyle(.secondary)
                }
                Text("Lockbox always locks when the screen locks or the Mac goes to sleep.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
