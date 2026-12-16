import AppKit
import ServiceManagement

enum PreferenceKey {
    static let appearanceMode = "appearanceMode"
    static let dockIconHidden = "dockIconHidden"
    static let menuBarEnabled = "menuBarEnabled"
    static let globalQuickAccessEnabled = "globalQuickAccessEnabled"
    static let autoLockSeconds = "autoLockSeconds"
    static let clipboardClearSeconds = "clipboardClearSeconds"
    static let cliAccessEnabled = "cliAccessEnabled"
    static let cliChangesEnabled = "cliChangesEnabled"
    static let favoriteSecretIds = "favoriteSecretIds"
    static let secretOrder = "secretOrder"
    static let lastSelectedSecretId = "lastSelectedSecretId"
    static let recoveryPromptDismissed = "recoveryPromptDismissed"
    static let recoveryKeyMissing = "recoveryKeyMissing"
    static let generatorLength = "generatorLength"
    static let generatorUpper = "generatorUpper"
    static let generatorDigits = "generatorDigits"
    static let generatorSymbols = "generatorSymbols"
}

enum PreferenceDefault {
    static let menuBarEnabled = true
    static let globalQuickAccessEnabled = true
    static let autoLockSeconds = 300
    static let clipboardClearSeconds = 30

    static func register() {
        UserDefaults.standard.register(defaults: [
            PreferenceKey.menuBarEnabled: menuBarEnabled,
            PreferenceKey.globalQuickAccessEnabled: globalQuickAccessEnabled,
            PreferenceKey.autoLockSeconds: autoLockSeconds,
            PreferenceKey.clipboardClearSeconds: clipboardClearSeconds,
        ])
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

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

    @MainActor
    func apply() {
        NSApp.appearance = appearance
    }

    static var saved: AppearanceMode {
        UserDefaults.standard.string(forKey: PreferenceKey.appearanceMode)
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }
}

@MainActor
enum DockVisibility {
    static var hidden: Bool {
        UserDefaults.standard.bool(forKey: PreferenceKey.dockIconHidden)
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

@MainActor
enum LoginLaunch {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func set(_ enabled: Bool) {
        if enabled {
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
    }

    static var wasLaunchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
                == keyAELaunchedAsLogInItem
    }
}

@MainActor
final class DefaultsChangeObserver {
    private let observer: NSObjectProtocol

    init(_ onChange: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated(onChange)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(observer)
    }
}
