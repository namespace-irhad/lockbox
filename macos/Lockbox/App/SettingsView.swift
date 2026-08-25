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

struct SettingsView: View {
    @AppStorage(AppearanceMode.defaultsKey) private var appearanceRaw = AppearanceMode.system.rawValue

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
            Picker("Appearance", selection: appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(20)
        .frame(width: 340)
    }
}
