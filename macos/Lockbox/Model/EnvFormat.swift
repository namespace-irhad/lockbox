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
        let trimmed = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [EditorField] = []
        for line in trimmed.components(separatedBy: .newlines) {
            var row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            if row.count > exportPrefix.count, row.lowercased().hasPrefix(exportPrefix) {
                row = String(row.dropFirst(exportPrefix.count)).trimmingCharacters(in: .whitespaces)
            }
            guard let separator = row.firstIndex(of: "=") else { return nil }
            let key = String(row[..<separator]).trimmingCharacters(in: .whitespaces)
            let value = String(row[row.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            let valueIsBase64Padding = value.hasPrefix("=")
            guard isValidKey(key), !valueIsBase64Padding else { return nil }
            fields.append(EditorField(name: key, value: decodeValue(value), hidden: true))
        }
        let looksLikePaddedBase64 = fields.count == 1 && fields[0].value.isEmpty && !trimmed.contains("\n")
        return fields.isEmpty || looksLikePaddedBase64 ? nil : fields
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
