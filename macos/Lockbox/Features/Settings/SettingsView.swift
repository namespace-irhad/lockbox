import SwiftUI

enum SettingsAction {
    case changePassword
    case regenerateRecovery
}

private struct SettingLabel: View {
    let title: LocalizedStringKey
    var caption: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GeneralSettingsView: View {
    @AppStorage(PreferenceKey.appearanceMode) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(PreferenceKey.menuBarEnabled) private var menuBarEnabled = PreferenceDefault.menuBarEnabled
    @AppStorage(PreferenceKey.globalQuickAccessEnabled) private var globalAccessEnabled =
        PreferenceDefault.globalQuickAccessEnabled
    @AppStorage(PreferenceKey.dockIconHidden) private var dockHiddenRaw = false
    @State private var launchState = LoginLaunch.isEnabled
    @State private var shortcutIsTaken = GlobalAccessController.shortcutIsTaken
    @SwiftUI.Environment(\.appearsActive) private var appearsActive

    private var launchAtLogin: Binding<Bool> {
        Binding(
            get: { launchState },
            set: { enabled in
                LoginLaunch.set(enabled)
                launchState = LoginLaunch.isEnabled
            }
        )
    }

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
            }
            Section("General") {
                Toggle("Show menu bar icon", isOn: $menuBarEnabled)
                    .disabled(dockHiddenRaw)
                Toggle("Hide Dock icon (menu bar only)", isOn: dockHidden)
                Toggle(isOn: $globalAccessEnabled) {
                    SettingLabel(
                        title: "Global quick access (⇧⌘Space)",
                        caption: shortcutIsTaken
                            ? "⇧⌘Space is used by another app. Quit it or turn its shortcut off."
                            : nil
                    )
                }
                Toggle(isOn: launchAtLogin) {
                    SettingLabel(
                        title: "Launch at login",
                        caption: LoginLaunch.requiresApproval
                            ? "Approve Lockbox in System Settings > General > Login Items."
                            : nil
                    )
                }
            }
        }
        .onAppear {
            launchState = LoginLaunch.isEnabled
            shortcutIsTaken = GlobalAccessController.shortcutIsTaken
        }
        .onChange(of: appearsActive) { _, active in
            if active {
                launchState = LoginLaunch.isEnabled
            }
        }
        .onChange(of: globalAccessEnabled) {
            DispatchQueue.main.async {
                shortcutIsTaken = GlobalAccessController.shortcutIsTaken
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SecuritySettingsView: View {
    @ObservedObject var security: SecurityStore
    let cliAccess: CLIAccess
    let onAction: (SettingsAction) -> Void
    @State private var autoLockSeconds = AutoLockController.timeoutSeconds
    @State private var clipboardClearSeconds = ClipboardService.clearSeconds

    private var touchID: Binding<Bool> {
        Binding(
            get: { security.canUnlockWithBiometrics },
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
            Section {
                Picker("Auto-lock after", selection: $autoLockSeconds) {
                    Text("Never").tag(0)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                }
                .disabled(security.stage != .unlocked)
                Picker("Clear clipboard after", selection: $clipboardClearSeconds) {
                    Text("10 seconds").tag(10)
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("90 seconds").tag(90)
                    Text("Never").tag(0)
                }
            } header: {
                Text("Locking")
            } footer: {
                Text("Lockbox always locks when the screen locks or the Mac goes to sleep.")
            }
            if security.stage == .unlocked {
                Section("Unlocking") {
                    if BiometricUnlock.isAvailable {
                        Toggle("Unlock with Touch ID", isOn: touchID)
                    }
                    Button("Change Master Password…") {
                        onAction(.changePassword)
                    }
                    Button(security.hasRecovery ? String(localized: "Regenerate Recovery Key…") : String(localized: "Generate Recovery Key…")) {
                        onAction(.regenerateRecovery)
                    }
                }
                Section("Command Line") {
                    CLIAccessSettings(access: cliAccess)
                }
            } else {
                Section {
                    Text("Unlock the vault to change security settings.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: autoLockSeconds) { _, seconds in
            AutoLockController.setTimeout(seconds: seconds)
        }
        .onChange(of: clipboardClearSeconds) { _, seconds in
            ClipboardService.setClearDelay(seconds: seconds)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CLIAccessSettings: View {
    @ObservedObject var access: CLIAccess

    var body: some View {
        Toggle(isOn: Binding(
            get: { access.isEnabled },
            set: { enabled in withAnimation(Motion.snap) { access.setEnabled(enabled) } }
        )) {
            SettingLabel(
                title: "Enable command-line access",
                caption: "When the vault is locked, a call from the lockbox tool asks you to unlock it."
            )
        }
        if access.isEnabled {
            CommandLineToolInstall()
            Toggle(isOn: Binding(get: { access.allowsChanges }, set: { access.setAllowsChanges($0) })) {
                SettingLabel(
                    title: "Allow command-line changes",
                    caption: "Lets the lockbox tool create, change and trash secrets. When this is off it can only read them."
                )
            }
        }
    }
}

private struct CommandLineToolInstall: View {
    private let tool = CommandLineTool.bundled
    @State private var isInstalled = CommandLineTool.bundled.isInstalled
    @State private var installedNow = false
    @State private var failure: String?

    private var linkFolder: String {
        tool.link.deletingLastPathComponent().path
    }

    private var caption: LocalizedStringKey {
        if installedNow {
            return "Installed. Try: lockbox run -- npm run dev"
        }
        if isInstalled {
            return "lockbox is linked at \(tool.link.path)."
        }
        return "Links lockbox into \(linkFolder). macOS asks for an administrator password if that folder needs one."
    }

    var body: some View {
        if tool.isBundled {
            LabeledContent {
                if isInstalled {
                    Text("Installed")
                } else {
                    Button("Install", action: install)
                }
            } label: {
                SettingLabel(title: "Command-line tool", caption: caption)
            }
            if let failure {
                ErrorText(message: failure)
            }
        } else {
            Text("This build does not include the lockbox tool. Run cargo build --release -p lockbox_cli in the Lockbox source folder and link target/release/lockbox into a folder on your PATH.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func install() {
        do {
            try tool.install()
            failure = nil
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? ""
            failure = String(localized: "Could not link lockbox into \(linkFolder). \(reason)")
        }
        isInstalled = tool.isInstalled
        installedNow = isInstalled
    }
}
