import Foundation

enum SecretMask {
    private static let dotCount = 6...28

    static func line(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        let dots = min(max(trimmed.count, dotCount.lowerBound), dotCount.upperBound)
        return String(repeating: "•", count: dots)
    }

    static func maskingValue(ofEnvLine envLine: String) -> String {
        guard let equals = envLine.firstIndex(of: "="),
              EnvFormat.isValidKey(String(envLine[..<equals]))
        else { return line(envLine) }
        let value = String(envLine[envLine.index(after: equals)...])
        guard !value.isEmpty, !value.hasPrefix("=") else { return line(envLine) }
        return envLine[...equals] + line(value)
    }
}
