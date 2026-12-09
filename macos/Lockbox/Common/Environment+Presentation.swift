import AppKit
import SwiftUI

extension Environment: CaseIterable {
    public static let allCases: [Environment] = [.development, .staging, .production]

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
        guard let environment = Environment.allCases.first(where: { $0.cliName == cliName }) else { return nil }
        self = environment
    }

    var tint: Color {
        switch self {
        case .development: return Theme.apiKey
        case .staging: return Theme.staging
        case .production: return Theme.production
        }
    }

    var menuDot: NSImage {
        NSImage.symbol("circle.fill", pointSize: 7, weight: .regular, color: NSColor(tint)) ?? NSImage()
    }
}
