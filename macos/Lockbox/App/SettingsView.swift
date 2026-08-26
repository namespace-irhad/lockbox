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
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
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

enum SettingsAction {
    case changePassword
    case regenerateRecovery
}

struct SettingsView: View {
    @ObservedObject var appState: AppState
    var onAction: (SettingsAction) -> Void
    @AppStorage(AppearanceMode.defaultsKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(AutoLockController.timeoutKey) private var autoLockSeconds = AutoLockController.defaultTimeout

    private var appearance: Binding<AppearanceMode> {
        Binding(
            get: { AppearanceMode(rawValue: appearanceRaw) ?? .system },
            set: { mode in
                appearanceRaw = mode.rawValue
                mode.apply()
            }
        )
    }

    private var touchID: Binding<Bool> {
        Binding(
            get: { appState.hasDeviceKey && BiometricUnlock.isEnrolled },
            set: { enabled in
                if enabled {
                    appState.enrollBiometrics()
                } else {
                    appState.disableBiometrics()
                }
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
            }

            Section("Security") {
                Picker("Auto-lock after", selection: $autoLockSeconds) {
                    Text("Never").tag(0)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                }
                Text("Lockbox always locks when the screen locks or the Mac goes to sleep.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if appState.stage == .unlocked {
                    if BiometricUnlock.isAvailable {
                        Toggle("Unlock with Touch ID", isOn: touchID)
                    }
                    Button("Change Master Password…") {
                        onAction(.changePassword)
                    }
                    Button(appState.hasRecovery ? "Regenerate Recovery Key…" : "Generate Recovery Key…") {
                        onAction(.regenerateRecovery)
                    }
                } else {
                    Text("Unlock the vault to change security settings.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
