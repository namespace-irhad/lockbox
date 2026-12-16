import Foundation

struct CLIProject {
    struct Reference {
        let name: String
        let title: String
        let field: String

        var line: String {
            "\(name) = \(title)/\(field)"
        }
    }

    let file: String
    let references: [Reference]
    let environment: String?
    let space: String?

    init(file: Any?, references: Any?, environment: String? = nil, space: String? = nil) throws {
        guard let file = file as? String, file.hasPrefix("/"),
              let entries = references as? [[String: String]], !entries.isEmpty
        else {
            throw CLIFailure.badRequest
        }
        self.file = file
        self.environment = environment
        self.space = space
        self.references = try entries.map { entry in
            guard let name = entry["name"], let title = entry["title"], let field = entry["field"] else {
                throw CLIFailure.badRequest
            }
            return Reference(name: name, title: title, field: field)
        }
        let shown = [file] + [environment, space].compactMap { $0 }
            + self.references.flatMap { [$0.name, $0.title, $0.field] }
        guard shown.allSatisfy(Self.isPlainText) else { throw CLIFailure.badRequest }
    }

    var directory: String {
        (file as NSString).deletingLastPathComponent
    }

    var lines: [String] {
        references.map(\.line)
    }

    var approvalKey: String {
        ([file, environment ?? "", space.map(LibraryNames.key) ?? ""] + lines.sorted()).joined(separator: "\n")
    }

    private static func isPlainText(_ text: String) -> Bool {
        !text.isEmpty && !text.unicodeScalars.contains(where: CLIText.isHidden)
    }
}
