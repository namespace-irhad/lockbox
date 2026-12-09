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

    init(file: Any?, references: Any?) throws {
        guard let file = file as? String, file.hasPrefix("/"),
              let entries = references as? [[String: String]], !entries.isEmpty
        else {
            throw CLIFailure.badRequest
        }
        self.file = file
        self.references = try entries.map { entry in
            guard let name = entry["name"], let title = entry["title"], let field = entry["field"] else {
                throw CLIFailure.badRequest
            }
            return Reference(name: name, title: title, field: field)
        }
        let shown = [file] + self.references.flatMap { [$0.name, $0.title, $0.field] }
        guard shown.allSatisfy(Self.isPlainText) else { throw CLIFailure.badRequest }
    }

    var directory: String {
        (file as NSString).deletingLastPathComponent
    }

    var lines: [String] {
        references.map(\.line)
    }

    var approvalKey: String {
        ([file] + lines.sorted()).joined(separator: "\n")
    }

    private static let lineBreakingCategories: Set<Unicode.GeneralCategory> = [
        .control, .lineSeparator, .paragraphSeparator,
    ]

    private static func isPlainText(_ text: String) -> Bool {
        !text.isEmpty && !text.unicodeScalars.contains {
            lineBreakingCategories.contains($0.properties.generalCategory) || $0.properties.isBidiControl
        }
    }
}
