import AppKit
import SwiftUI

extension Environment {
    var label: String {
        switch self {
        case .development: return String(localized: "Dev")
        case .staging: return String(localized: "Staging")
        case .production: return String(localized: "Prod")
        }
    }

    var cliName: String {
        switch self {
        case .development: return "dev"
        case .staging: return "staging"
        case .production: return "prod"
        }
    }

    init?(cliName: String) {
        switch cliName {
        case "dev": self = .development
        case "staging": self = .staging
        case "prod": self = .production
        default: return nil
        }
    }

    var tint: Color {
        switch self {
        case .development: return Theme.apiKey
        case .staging: return Theme.staging
        case .production: return Theme.production
        }
    }

    var menuDot: NSImage {
        let dot = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil) ?? NSImage()
        let configuration = NSImage.SymbolConfiguration(pointSize: 7, weight: .regular)
            .applying(.init(paletteColors: [NSColor(tint)]))
        return dot.withSymbolConfiguration(configuration) ?? dot
    }
}
