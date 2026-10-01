import Foundation

enum EnvFormat {
    static func encode(_ fields: [EditorField]) -> String {
        let rows = fields.filter { field in
            !field.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !field.value.isEmpty
        }
        guard !rows.isEmpty else { return "" }
        if rows.count == 1 {
            let row = rows[0]
            if row.value.contains(where: \.isNewline)
                || row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return row.value
            }
            return "\(sanitizeKey(row.name))=\(escapeValue(row.value))"
        }
        return rows.compactMap { row -> String? in
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return "\(sanitizeKey(name))=\(escapeValue(row.value))"
        }.joined(separator: "\n")
    }

    static func sanitizeKey(_ key: String) -> String {
        var chars: [Character] = []
        var lastUnderscore = false
        for scalar in key.uppercased().unicodeScalars {
            let isAllowed =
                (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
            if isAllowed {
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
                case _ where char.isNewline: escaped += "\\n"
                default: escaped.append(char)
                }
            }
            return "\"\(escaped)\""
        }
        if value.contains(" ") || value.contains("#") {
            return "\"\(value)\""
        }
        return value
    }

    /// Returns nil unless every non-blank, non-comment line is a `KEY=value` assignment.
    static func parse(_ raw: String) -> [EditorField]? {
        let trimmed = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var fields: [EditorField] = []
        for line in trimmed.components(separatedBy: .newlines) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row.hasPrefix("#") { continue }
            var normalized = row
            if normalized.count > 7, normalized.lowercased().hasPrefix("export ") {
                normalized = String(normalized.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            }
            guard let separator = normalized.firstIndex(of: "=") else { return nil }
            let key = String(normalized[..<separator]).trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else { return nil }
            let rawValue = String(normalized[normalized.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            // `abc==` is base64 padding, not an assignment.
            guard !rawValue.hasPrefix("=") else { return nil }
            fields.append(EditorField(name: key, value: decodeValue(rawValue), hidden: true))
        }
        // A lone `abc=` is far more likely a base64 value than an empty variable.
        if fields.count == 1, fields[0].value.isEmpty, !trimmed.contains("\n") {
            return nil
        }
        return fields.isEmpty ? nil : fields
    }

    private static func isValidKey(_ key: String) -> Bool {
        var scalars = key.unicodeScalars.makeIterator()
        guard let first = scalars.next() else { return false }
        let firstOk = first == "_"
            || (first >= "A" && first <= "Z")
            || (first >= "a" && first <= "z")
        guard firstOk else { return false }
        while let scalar = scalars.next() {
            let ok = scalar == "_"
                || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
            if !ok { return false }
        }
        return true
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
