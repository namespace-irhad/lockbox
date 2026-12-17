import Foundation

enum ReorderRow: Equatable {
    case header(String)
    case item(String, group: String)
    case fixed

    fileprivate var itemId: String? {
        if case .item(let id, _) = self { return id }
        return nil
    }

    fileprivate var headerName: String? {
        if case .header(let name) = self { return name }
        return nil
    }
}

enum ReorderTarget: Equatable {
    case slot(Int)
    case into(String)
}

enum ReorderDrop: Equatable {
    case beside(String, after: Bool)
    case into(String)
}

enum Reorder {
    static func dropIndex(moving index: Int, by translation: CGFloat, heights: [CGFloat], spacing: CGFloat) -> Int {
        guard heights.indices.contains(index) else { return index }
        let centers = centers(of: heights, spacing: spacing)
        return slot(for: centers[index] + translation, moving: index, centers: centers)
    }

    static func offset(of index: Int, moving from: Int, to: Int, gap: CGFloat) -> CGFloat {
        if from < index && index <= to { return -gap }
        if to <= index && index < from { return gap }
        return 0
    }

    static func target(
        moving index: Int,
        by translation: CGFloat,
        in rows: [ReorderRow],
        heights: [CGFloat],
        spacing: CGFloat
    ) -> ReorderTarget? {
        guard rows.indices.contains(index), heights.count == rows.count, case .item(_, let group) = rows[index]
        else { return nil }
        let centers = centers(of: heights, spacing: spacing)
        let center = centers[index] + translation
        for (row, (middle, height)) in zip(rows, zip(centers, heights)) {
            if let folder = row.headerName, folder != group, abs(center - middle) <= height / 2 {
                return .into(folder)
            }
        }
        let firstSlot = rows.first?.headerName == nil ? 0 : 1
        return .slot(max(slot(for: center, moving: index, centers: centers), firstSlot))
    }

    static func drop(moving index: Int, to target: ReorderTarget, in rows: [ReorderRow]) -> ReorderDrop? {
        guard rows.indices.contains(index), case .item(_, let group) = rows[index] else { return nil }
        switch target {
        case .into(let folder):
            return folder == group ? nil : .into(folder)
        case .slot(let slot):
            guard slot != index else { return nil }
            var rest = rows
            rest.remove(at: index)
            let slot = min(max(slot, 0), rest.count)
            let above = rest[..<slot].reversed().prefix { $0.headerName == nil }
            let below = rest[slot...].prefix { $0.headerName == nil }
            if let anchor = above.lazy.compactMap(\.itemId).first {
                return .beside(anchor, after: true)
            }
            if let anchor = below.lazy.compactMap(\.itemId).first {
                return .beside(anchor, after: false)
            }
            guard let folder = rest[..<slot].last(where: { $0.headerName != nil })?.headerName, folder != group
            else { return nil }
            return .into(folder)
        }
    }

    private static func centers(of heights: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        var top: CGFloat = 0
        return heights.map { height in
            defer { top += height + spacing }
            return top + height / 2
        }
    }

    private static func slot(for center: CGFloat, moving index: Int, centers: [CGFloat]) -> Int {
        centers.indices.filter { $0 != index && centers[$0] < center }.count
    }
}
