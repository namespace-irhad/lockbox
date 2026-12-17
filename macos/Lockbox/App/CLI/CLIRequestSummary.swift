import Foundation

struct CLIRequestSummary: Equatable {
    static let reasonLimit = 200

    let action: String
    let reason: String?
    var grant: String?
    var caller: String?

    static func reasonLine(_ reason: String) -> String {
        String(localized: "Reason given: “\(reason)”")
    }

    static func grantLine(path: String, allowsChanges: Bool) -> String {
        let shownPath = CLIText.escaped(path)
        return allowsChanges
            ? String(localized: "Unlocking here lets \(shownPath) read and change your secrets until the vault locks.")
            : String(localized: "Unlocking here lets \(shownPath) read your secrets until the vault locks.")
    }
}

@MainActor
final class CLIPendingRequests: ObservableObject {
    @Published private(set) var summaries: [CLIRequestSummary] = []
    @Published var keepsUnlocked = false
    private(set) var isAuthenticatingHere = false

    nonisolated init() {}

    func noteAuthenticationStarted() {
        isAuthenticatingHere = true
    }

    func noteAuthenticationFailed() {
        isAuthenticatingHere = false
    }

    var first: CLIRequestSummary? {
        summaries.first
    }

    var others: String? {
        let count = summaries.count - 1
        return count > 0 ? String(localized: "and \(count) more requests") : nil
    }

    func add(_ summary: CLIRequestSummary) {
        summaries.append(summary)
    }

    func clear() {
        summaries.removeAll()
        keepsUnlocked = false
        isAuthenticatingHere = false
    }
}

enum CLIText {
    private static let shownLimit = 60
    private static let lineBreakingCategories: Set<Unicode.GeneralCategory> = [
        .control, .lineSeparator, .paragraphSeparator,
    ]

    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        lineBreakingCategories.contains(scalar.properties.generalCategory) || scalar.properties.isBidiControl
    }

    static func shown(_ text: String) -> String {
        shown(text, limit: shownLimit)
    }

    static func escaped(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        return scalars.enumerated().map { index, scalar in
            let isEdgeSpace = scalar == " " && (index == 0 || index == scalars.count - 1)
            let needsEscape = isHidden(scalar) || isEdgeSpace || scalar == "\\"
                || scalar.properties.isDefaultIgnorableCodePoint
                || (scalar.properties.isWhitespace && scalar != " ")
            return needsEscape ? String(format: "\\u{%04X}", scalar.value) : String(scalar)
        }.joined()
    }

    static func shown(_ text: String, limit: Int) -> String {
        var line = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if !isHidden(scalar) {
                line.append(scalar)
            } else if scalar.properties.isWhitespace {
                line.append(" ")
            }
        }
        let trimmed = String(line).trimmingCharacters(in: .whitespaces)
        return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
    }
}

extension CLIRequest {
    func summary(requester: String) -> CLIRequestSummary {
        let reason = string("reason").map(CLIText.shown) ?? ""
        return CLIRequestSummary(
            action: action(by: CLIText.shown(requester)),
            reason: reason.isEmpty ? nil : reason
        )
    }

    private func action(by caller: String) -> String {
        let name = shown("query")
        let action: String = switch command {
        case .list:
            String(localized: "\(caller) wants to list your secret names")
        case .get:
            String(localized: "\(caller) wants to read “\(name)”")
        case .fields:
            String(localized: "\(caller) wants to see the field names of “\(name)”")
        case .totp:
            String(localized: "\(caller) wants a one-time code from “\(name)”")
        case .run:
            runAction(by: caller, name: name)
        case .create:
            String(localized: "\(caller) wants to create “\(shown("title"))”")
        case .set:
            String(localized: "\(caller) wants to change “\(name)”")
        case .trash:
            String(localized: "\(caller) wants to move “\(name)” to the trash")
        }
        let scope = [string("environment"), string("space")].compactMap { $0 }.map(CLIText.shown)
        return scope.isEmpty ? action : "\(action) (\(scope.joined(separator: ", ")))"
    }

    private func runAction(by caller: String, name: String) -> String {
        let program = string("program").map { "`\(CLIText.shown($0))`" } ?? String(localized: "a command")
        guard let project else {
            return String(localized: "\(caller) wants to run \(program) with secrets from “\(name)”")
        }
        let lines = String(localized: "\(project.references.count) lines")
        return String(localized: "\(caller) wants to run \(program) with secrets from .lockbox (\(lines))")
    }

    private func shown(_ key: String) -> String {
        CLIText.shown(string(key) ?? "")
    }
}
