import SwiftUI

extension Environment {
    var label: String {
        switch self {
        case .development: return "Dev"
        case .staging: return "Staging"
        case .production: return "Prod"
        }
    }

    var tint: Color {
        switch self {
        case .development: return .secondary
        case .staging: return .orange
        case .production: return .red
        }
    }
}
