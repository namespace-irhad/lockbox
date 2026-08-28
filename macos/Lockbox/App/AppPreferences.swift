import AppKit
import ServiceManagement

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

enum SettingsAction {
    case changePassword
    case regenerateRecovery
}

final class DefaultsChangeObserver {
    private var observer: NSObjectProtocol?

    init(_ onChange: @escaping () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            onChange()
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
