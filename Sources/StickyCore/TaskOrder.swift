import Foundation

/// Display preferences use stable IDs; task content and completion dates stay in their original stores.
public enum TaskOrder {
    public static func arrange<Item: Identifiable>(_ items: [Item], using order: [String]) -> [Item]
    where Item.ID == String {
        var remaining = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let saved = order.compactMap { remaining.removeValue(forKey: $0) }
        return saved + items.filter { remaining[$0.id] != nil }
    }

    public static func unfinishedFirst<Item>(_ items: [Item], completed: (Item) -> Bool) -> [Item] {
        items.filter { !completed($0) } + items.filter { completed($0) }
    }

    /// Dates take priority; the existing rank breaks ties within the same day only.
    public static func scheduled<Item>(_ items: [Item], completed: (Item) -> Bool,
                                        deadline: (Item) -> String, completionDay: (Item) -> String) -> [Item] {
        items.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if completed(x) != completed(y) { return !completed(x) }
            if completed(x) {
                let left = completionDay(x), right = completionDay(y)
                if left != right { return left > right }
            } else {
                let left = deadline(x), right = deadline(y)
                if left != right {
                    if left.isEmpty { return false }
                    if right.isEmpty { return true }
                    return left < right
                }
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    public static func moving(_ source: String, to target: String, in ids: [String]) -> [String] {
        guard source != target, let from = ids.firstIndex(of: source), let to = ids.firstIndex(of: target) else {
            return ids
        }
        var result = ids
        result.remove(at: from)
        result.insert(source, at: to)
        return result
    }
}
