import SwiftUI

extension SecretType {
    var label: String {
        switch self {
        case .apiKey: return String(localized: "API keys")
        case .token: return String(localized: "Tokens")
        case .sshKey: return String(localized: "SSH keys")
        case .envFile: return String(localized: "Env files")
        case .secureItem: return String(localized: "Secure items")
        }
    }

    var singular: String {
        switch self {
        case .apiKey: return String(localized: "API key")
        case .token: return String(localized: "Token")
        case .sshKey: return String(localized: "SSH key")
        case .envFile: return String(localized: "Env file")
        case .secureItem: return String(localized: "Secure item")
        }
    }

    var defaultTitle: String {
        String(localized: "New \(singular.lowercased())")
    }

    var cliName: String {
        switch self {
        case .apiKey: return "api-key"
        case .token: return "token"
        case .sshKey: return "ssh-key"
        case .envFile: return "env-file"
        case .secureItem: return "secure-item"
        }
    }

    init?(cliName: String) {
        switch cliName {
        case "api-key": self = .apiKey
        case "token": self = .token
        case "ssh-key": self = .sshKey
        case "env-file": self = .envFile
        case "secure-item": self = .secureItem
        default: return nil
        }
    }

    var bodyLabel: String {
        self == .sshKey
            ? String(localized: "Private Key")
            : String(localized: "Content")
    }

    var bodyPlaceholder: String {
        self == .sshKey
            ? String(localized: "Paste a private key…")
            : String(localized: "Paste a .env file…")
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
        case .secureItem: return "shield.fill"
        }
    }

    var tint: Color {
        switch self {
        case .apiKey: return Theme.apiKey
        case .token: return Theme.token
        case .sshKey: return Theme.sshKey
        case .envFile: return Theme.envFile
        case .secureItem: return Theme.secureItem
        }
    }
}
