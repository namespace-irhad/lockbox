import Foundation

enum EnvFormat {
    private static let exportPrefix = "export "

    static func encode(_ fields: [EditorField]) -> String {
        let rows = fields.filter { !$0.trimmedName.isEmpty || !$0.value.isEmpty }
        if rows.count == 1, let row = rows.first,
           row.trimmedName.isEmpty || row.value.contains(where: \.isNewline)
        {
            return row.value
        }
        return rows
            .filter { !$0.trimmedName.isEmpty }
            .map { "\($0.exportedName)=\(escapeValue($0.value))" }
            .joined(separator: "\n")
    }

    static func sanitizeKey(_ key: String) -> String {
        var chars: [Character] = []
        var lastUnderscore = false
        for scalar in key.uppercased().unicodeScalars {
            if isKeyCharacter(scalar) {
                chars.append(Character(scalar))
                lastUnderscore = scalar == "_"
            } else if !lastUnderscore {
                chars.append("_")
                lastUnderscore = true
            }
        }
        var sanitized = String(chars)
        if let first = sanitized.first, first.isNumber {
            sanitized = "_" + sanitized
        }
        return sanitized.isEmpty ? "_" : sanitized
    }

    static func escapeValue(_ value: String) -> String {
        let value = value.replacingOccurrences(of: "\r\n", with: "\n")
        if value.contains(where: { $0.isNewline || $0 == "\"" || $0 == "'" || $0 == "\\" }) {
            var escaped = ""
            for char in value {
                switch char {
                case "\\": escaped += "\\\\"
                case "\"": escaped += "\\\""
                case "\r": escaped += "\\r"
                case _ where char.isNewline: escaped += "\\n"
                default: escaped.append(char)
                }
            }
            return "\"\(escaped)\""
        }
        let hasOuterWhitespace = value != value.trimmingCharacters(in: .whitespaces)
        if value.contains(" ") || value.contains("#") || value.hasPrefix("=") || hasOuterWhitespace {
            return "\"\(value)\""
        }
        return value
    }

    static func parseStrict(_ raw: String) -> [EditorField]? {
        let rows = lines(of: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        var fields: [EditorField] = []
        for line in rows {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            guard let assignment = assignment(in: row), !assignment.value.hasPrefix("=") else { return nil }
            fields.append(EditorField(name: assignment.key, value: decodeValue(assignment.value), hidden: true))
        }
        let looksLikePaddedBase64 = fields.count == 1 && fields[0].value.isEmpty && rows.count == 1
        return fields.isEmpty || looksLikePaddedBase64 ? nil : fields
    }

    enum UpdateError: Error {
        case unreadable
        case duplicateKey
        case unsupportedValue
    }

    static func setting(_ key: String, to value: String, in body: String) throws -> String {
        guard !value.contains(where: \.isNewline) else { throw UpdateError.unsupportedValue }
        let line = "\(key)=\(escapeValue(value))"
        guard parseStrict(line)?.first?.value == value else { throw UpdateError.unsupportedValue }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return line }
        guard let assignments = editableAssignments(in: body) else { throw UpdateError.unreadable }
        var foldedKeys: Set<String> = []
        for assignment in assignments where !foldedKeys.insert(assignment.key.lowercased()).inserted {
            throw UpdateError.duplicateKey
        }
        var rows = lines(of: body)
        if let target = assignments.first(where: { $0.key.lowercased() == key.lowercased() }) {
            guard target.key == key else { throw UpdateError.duplicateKey }
            rows[target.line] = target.export + line
        } else {
            let endsWithNewline = rows.last?.isEmpty == true
            rows.insert(line, at: endsWithNewline ? rows.count - 1 : rows.count)
        }
        let updated = rows.joined(separator: "\n")
        guard let reread = parseStrict(updated) else { throw UpdateError.unreadable }
        guard reread.first(where: { $0.name == key })?.value == value else { throw UpdateError.unsupportedValue }
        return updated
    }

    private static func editableAssignments(in body: String) -> [(line: Int, export: String, key: String)]? {
        guard parseStrict(body) != nil else { return nil }
        var assignments: [(line: Int, export: String, key: String)] = []
        for (index, line) in lines(of: body).enumerated() {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            guard let assignment = assignment(in: row), isPlainValue(assignment.value) else { return nil }
            assignments.append((index, assignment.export, assignment.key))
        }
        return assignments
    }

    private static func isPlainValue(_ value: String) -> Bool {
        let special: Set<Character> = ["\"", "'", "`", "\\"]
        if !value.contains(where: special.contains) {
            return !value.contains(" #")
        }
        guard let quote = value.first, quote == "\"" || quote == "'", value.count >= 2, value.last == quote
        else { return false }
        return !value.dropFirst().dropLast().contains(where: special.contains)
    }

    private static func lines(of text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
    }

    private static func assignment(in row: String) -> (export: String, key: String, value: String)? {
        var export = ""
        var rest = row
        if row.count > exportPrefix.count, row.lowercased().hasPrefix(exportPrefix) {
            export = String(row.prefix(exportPrefix.count))
            rest = String(row.dropFirst(exportPrefix.count)).trimmingCharacters(in: .whitespaces)
        }
        guard let separator = rest.firstIndex(of: "=") else { return nil }
        let key = String(rest[..<separator]).trimmingCharacters(in: .whitespaces)
        let value = String(rest[rest.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
        return isValidKey(key) ? (export, key, value) : nil
    }

    static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, isKeyStart(first) else { return false }
        return key.unicodeScalars.allSatisfy(isKeyCharacter)
    }

    private static func isKeyStart(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
    }

    private static func isKeyCharacter(_ scalar: Unicode.Scalar) -> Bool {
        isKeyStart(scalar) || ("0"..."9").contains(scalar)
    }

    private static func decodeValue(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if value.hasPrefix("\""), value.hasSuffix("\"") {
            return unescape(String(value.dropFirst().dropLast()))
        }
        if value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    private static func unescape(_ value: String) -> String {
        var output = ""
        var iterator = value.makeIterator()
        while let char = iterator.next() {
            guard char == "\\", let next = iterator.next() else {
                output.append(char)
                continue
            }
            switch next {
            case "n": output.append("\n")
            case "r": output.append("\r")
            case "\\": output.append("\\")
            case "\"": output.append("\"")
            default:
                output.append(char)
                output.append(next)
            }
        }
        return output
    }
}
