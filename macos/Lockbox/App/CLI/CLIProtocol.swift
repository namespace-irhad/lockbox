import Foundation

enum CLICommand: String {
    case list
    case get
    case run
    case fields
    case totp
    case create
    case set
    case trash

    static let protocolSuffix = "-v2"
    static let protocolVersion = 2

    var changesVault: Bool {
        self == .create || self == .set || self == .trash
    }
}

struct UnresolvedReference: Equatable {
    enum Reason: String {
        case notFound = "not-found"
        case ambiguous
        case noField = "no-field"
        case ambiguousField = "ambiguous-field"
    }

    let name: String
    let reason: Reason
    let title: String
    let field: String
}

enum CLIFailure: Error {
    case badRequest
    case disabled
    case busy
    case locked
    case unlockTimedOut
    case denied
    case projectDenied
    case approvalPending
    case changesDisabled
    case tooLarge
    case notFound
    case empty
    case noField
    case ambiguousField
    case noOneTimeCode
    case unknownType
    case unknownEnvironment
    case changed
    case unreadableEnvFile
    case invalidVariable
    case duplicateVariable
    case unsupportedValue
    case envFileNeedsNewerTool
    case ambiguous([SecretSummary])
    case unresolved([UnresolvedReference], environment: String?, space: String?)
    case failed(reason: String?)

    var code: String {
        switch self {
        case .badRequest: return "bad-request"
        case .disabled: return "disabled"
        case .busy: return "busy"
        case .locked: return "locked"
        case .unlockTimedOut: return "unlock-timed-out"
        case .denied: return "denied"
        case .projectDenied: return "project-denied"
        case .approvalPending: return "approval-pending"
        case .changesDisabled: return "changes-disabled"
        case .tooLarge: return "too-large"
        case .notFound: return "not-found"
        case .empty: return "empty"
        case .noField: return "no-field"
        case .ambiguousField: return "ambiguous-field"
        case .noOneTimeCode: return "no-totp"
        case .unknownType: return "unknown-type"
        case .unknownEnvironment: return "unknown-environment"
        case .changed: return "changed"
        case .unreadableEnvFile: return "unreadable-env-file"
        case .invalidVariable: return "invalid-variable"
        case .duplicateVariable: return "duplicate-variable"
        case .unsupportedValue: return "unsupported-value"
        case .envFileNeedsNewerTool: return "update-the-lockbox-tool-to-set-env-file-variables"
        case .ambiguous: return "ambiguous"
        case .unresolved: return "unresolved"
        case .failed: return "failed"
        }
    }

    var response: [String: Any] {
        details.merging(["ok": false, "error": code, "protocol": CLICommand.protocolVersion]) { $1 }
    }

    private var details: [String: Any] {
        switch self {
        case .unknownType:
            return ["allowed": SecretType.allCases.map(\.cliName)]
        case .unknownEnvironment:
            return ["allowed": Environment.allCases.map(\.cliName)]
        case .ambiguous(let matches):
            return ["candidates": matches.map {
                ["title": $0.title, "space": $0.space, "environment": $0.environment.cliName]
            }]
        case .unresolved(let references, let environment, let space):
            let listed = references.map {
                ["name": $0.name, "reason": $0.reason.rawValue, "title": $0.title, "field": $0.field]
            }
            let scope = [("environment", environment), ("space", space)].compactMap { key, value in
                value.map { (key, $0 as Any) }
            }
            return ["references": listed].merging(scope) { $1 }
        case .failed(let reason):
            return reason.map { ["reason": $0] } ?? [:]
        default:
            return [:]
        }
    }
}
