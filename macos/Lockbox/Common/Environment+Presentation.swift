import SwiftUI

extension Environment {
    var label: String {
        switch self {
        case .development: return String(localized: "Dev")
        case .staging: return String(localized: "Staging")
        case .production: return String(localized: "Prod")
        }
    }

    var tint: Color {
        switch self {
        case .development: return .secondary
        case .staging: return Theme.staging
        case .production: return Theme.production
        }
    }
}
