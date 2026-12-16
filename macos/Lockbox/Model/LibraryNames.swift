import Foundation

enum LibraryNames {
    static func key(_ name: String) -> String {
        var lowered = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            lowered.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
        }
        return String(lowered).decomposedStringWithCanonicalMapping
    }

    static func same(_ name: String, _ other: String) -> Bool {
        key(name).unicodeScalars.elementsEqual(key(other).unicodeScalars)
    }

    static func unique(_ names: some Sequence<String>) -> [String] {
        var seen: Set<String> = []
        return names.filter { seen.insert(key($0)).inserted }
    }

    static func sorted(_ names: some Sequence<String>) -> [String] {
        unique(names).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func including(_ name: String, in names: [String]) -> [String] {
        guard names.contains(where: { same($0, name) }) else { return names + [name] }
        return names.map { same($0, name) ? name : $0 }
    }

    static func ordered(_ names: some Sequence<String>, by order: [String]) -> [String] {
        let alphabetical = sorted(names)
        let ranked = unique(order.compactMap { wanted in alphabetical.first { same($0, wanted) } })
        return ranked + alphabetical.filter { name in !ranked.contains { same($0, name) } }
    }

    static func renaming(_ old: String, to new: String, in order: [String]) -> [String] {
        unique(order.map { same($0, old) ? new : $0 })
    }

    static func moving(_ item: String, beside target: String, after: Bool, in order: [String]) -> [String]? {
        guard item != target, order.contains(item) else { return nil }
        var moved = order.filter { $0 != item }
        guard let index = moved.firstIndex(of: target) else { return nil }
        moved.insert(item, at: after ? index + 1 : index)
        return moved
    }
}

struct LibraryUIState: Codable, Equatable {
    var folderOrders: [String: [String]] = [:]

    init(folderOrders: [String: [String]] = [:]) {
        self.folderOrders = folderOrders
    }

    init(json: String) {
        self = (try? JSONDecoder().decode(Self.self, from: Data(json.utf8))) ?? Self()
    }

    var json: String {
        guard !folderOrders.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
