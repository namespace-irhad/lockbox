import SwiftUI

extension SecretType {
    var label: String {
        switch self {
        case .apiKey: return "API keys"
        case .token: return "Tokens"
        case .sshKey: return "SSH keys"
        case .envFile: return "Env files"
        case .secureItem: return "Secure items"
        }
    }

    var singular: String {
        switch self {
        case .apiKey: return "API key"
        case .token: return "Token"
        case .sshKey: return "SSH key"
        case .envFile: return "Env file"
        case .secureItem: return "Secure item"
        }
    }

    static let all: [SecretType] = [
        .apiKey, .token, .sshKey, .envFile, .secureItem,
    ]

    var usesTextEditor: Bool {
        self == .envFile || self == .sshKey
    }

    var starterFields: [SecretField] {
        let name: String
        switch self {
        case .apiKey: name = "key"
        case .token: name = "token"
        case .sshKey: name = "key"
        case .envFile: name = "content"
        case .secureItem: name = "secret"
        }
        return [SecretField(name: name, value: "", hidden: true)]
    }

    var symbol: String {
        switch self {
        case .apiKey: return "chevron.left.forwardslash.chevron.right"
        case .token: return "key.fill"
        case .sshKey: return "terminal.fill"
        case .envFile: return "doc.plaintext.fill"
        case .secureItem: return "lock.fill"
        }
    }

    var tint: Color {
        switch self {
        case .apiKey: return .blue
        case .token: return .purple
        case .sshKey: return .teal
        case .envFile: return .green
        case .secureItem: return .gray
        }
    }
}
