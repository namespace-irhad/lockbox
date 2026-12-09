import SwiftUI

extension SecretType: CaseIterable {
    public static let allCases: [SecretType] = [.apiKey, .token, .sshKey, .envFile, .secureItem]

    var label: String {
        switch self {
        case .apiKey: return String(localized: "API Keys")
        case .token: return String(localized: "Tokens")
        case .sshKey: return String(localized: "SSH Keys")
        case .envFile: return String(localized: "Env Files")
        case .secureItem: return String(localized: "Secure Items")
        }
    }

    var singular: String {
        switch self {
        case .apiKey: return String(localized: "API Key")
        case .token: return String(localized: "Token")
        case .sshKey: return String(localized: "SSH Key")
        case .envFile: return String(localized: "Env File")
        case .secureItem: return String(localized: "Secure Item")
        }
    }

    var defaultTitle: String {
        switch self {
        case .apiKey: return String(localized: "New API key")
        case .token: return String(localized: "New token")
        case .sshKey: return String(localized: "New SSH key")
        case .envFile: return String(localized: "New env file")
        case .secureItem: return String(localized: "New secure item")
        }
    }

    var emptyListTitle: LocalizedStringKey {
        switch self {
        case .apiKey: return "No API keys yet"
        case .token: return "No tokens yet"
        case .sshKey: return "No SSH keys yet"
        case .envFile: return "No env files yet"
        case .secureItem: return "No secure items yet"
        }
    }

    var addButtonTitle: LocalizedStringKey {
        switch self {
        case .apiKey: return "Add API Key"
        case .token: return "Add Token"
        case .sshKey: return "Add SSH Key"
        case .envFile: return "Add Env File"
        case .secureItem: return "Add Secure Item"
        }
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
        guard let type = SecretType.allCases.first(where: { $0.cliName == cliName }) else { return nil }
        self = type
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

    var usesTextEditor: Bool {
        self == .envFile || self == .sshKey
    }

    var starterFieldName: String {
        switch self {
        case .apiKey, .sshKey: return "key"
        case .token: return "token"
        case .envFile: return "content"
        case .secureItem: return "secret"
        }
    }

    func starterFieldName(title: String) -> String {
        let prefix = EnvFormat.sanitizeKey(title).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        guard !usesTextEditor, title != defaultTitle, !prefix.isEmpty else { return starterFieldName }
        let ending = EnvFormat.sanitizeKey(starterFieldName)
        if prefix == ending || prefix.hasSuffix("_\(ending)") {
            return EnvFormat.sanitizeKey(prefix)
        }
        return EnvFormat.sanitizeKey(self == .apiKey ? "\(prefix)_API_KEY" : "\(prefix)_\(ending)")
    }

    var menuIcon: NSImage {
        NSImage.symbol(symbol, pointSize: 12, weight: .semibold, color: NSColor(tint)) ?? NSImage()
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
