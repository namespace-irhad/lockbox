import AppKit
import SwiftUI

extension Environment: CaseIterable {
    public static let allCases: [Environment] = [.none, .development, .staging, .production]

    var label: String {
        switch self {
        case .none: return String(localized: "None")
        case .development: return String(localized: "Dev")
        case .staging: return String(localized: "Staging")
        case .production: return String(localized: "Prod")
        }
    }

    var badgeLabel: String? {
        self == Environment.none ? nil : label
    }

    var cliName: String {
        switch self {
        case .none: return "none"
        case .development: return "dev"
        case .staging: return "staging"
        case .production: return "prod"
        }
    }

    init?(cliName: String) {
        guard let environment = Environment.allCases.first(where: { $0.cliName == cliName }) else { return nil }
        self = environment
    }

    var tint: Color {
        switch self {
        case .none: return Color.secondary
        case .development: return Theme.apiKey
        case .staging: return Theme.staging
        case .production: return Theme.production
        }
    }

    var menuDot: NSImage {
        let image = self == Environment.none
            ? NSImage.symbol("circle", pointSize: 7, weight: .regular)
            : NSImage.symbol("circle.fill", pointSize: 7, weight: .regular, color: NSColor(tint))
        return image ?? NSImage()
    }
}
