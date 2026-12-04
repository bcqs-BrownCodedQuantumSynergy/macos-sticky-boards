import Foundation

public struct TodoCategory: Codable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var colorKey: String
    public var legacyName: String?
    public init(id: String = UUID().uuidString.lowercased(), name: String, colorKey: String? = nil, legacyName: String? = nil) {
        self.id = id; self.name = name; self.colorKey = colorKey ?? "category-" + id; self.legacyName = legacyName
    }
}

public struct TodoState: Codable, Equatable {
    public var items: [TodoItem]
    public var categories: [TodoCategory]
    public init(items: [TodoItem], categories: [TodoCategory]) { self.items = items; self.categories = categories }
}

public enum TodoCategoryRules {
    public static let defaultNames = ["Payments", "Connections", "Meals", "Tasks"]
    public static var defaults: [TodoCategory] {
        defaultNames.map { TodoCategory(id: "default-" + $0.lowercased(), name: $0, colorKey: $0) }
    }
    public static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    public static func validatedName(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80,
              name.utf8.allSatisfy({ (32...126).contains($0) }),
              name.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }) else {
            throw TodoFailure.message("分类名称请使用英文，可包含数字、空格和常用符号，长度不超过80个字符")
        }
        return name
    }
    public static func englishAlias(_ name: String) -> String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "餐会": return "Meals"
        case "Other", "其他": return "Tasks"
        default: return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    public static func initialState(items: [TodoItem]) -> TodoState {
        var categories = defaults
        var reserved = Set(items.compactMap { try? validatedName(englishAlias($0.category)) }.map(key))
        reserved.formUnion(defaultNames.map(key))
        var renamed: [String: String] = [:]
        var rewritten = items
        for index in rewritten.indices {
            let original = rewritten[index].category
            let alias = englishAlias(original)
            if let saved = renamed[original] { rewritten[index].category = saved; continue }
            let name: String
            if let valid = try? validatedName(alias) { name = valid }
            else {
                var number = 1
                while reserved.contains(key("Category \(number)")) { number += 1 }
                name = "Category \(number)"; reserved.insert(key(name))
            }
            if let existing = categories.first(where: { key($0.name) == key(name) }) {
                renamed[original] = existing.name; rewritten[index].category = existing.name
            } else {
                let identity = "legacy-" + Data(original.utf8).base64EncodedString()
                categories.append(TodoCategory(id: identity, name: name, colorKey: original,
                    legacyName: original == name ? nil : original))
                renamed[original] = name; rewritten[index].category = name
            }
        }
        let custom = categories.dropFirst(defaultNames.count).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return TodoState(items: rewritten, categories: Array(categories.prefix(defaultNames.count)) + custom)
    }
    public static func validate(_ categories: [TodoCategory]) throws {
        guard !categories.isEmpty else { throw TodoFailure.message("请至少保留一个分类") }
        guard Set(categories.map(\.id)).count == categories.count,
              categories.allSatisfy({ !$0.id.isEmpty && !$0.colorKey.isEmpty }) else {
            throw TodoFailure.message("分类编号有误，请重新读取")
        }
        var names = Set<String>()
        for category in categories {
            let name = try validatedName(category.name)
            guard name == category.name, names.insert(key(name)).inserted else {
                throw TodoFailure.message("分类名称重复，请使用不同的英文名称")
            }
        }
    }
    public static func destination(for name: String, baseline: [TodoCategory], updated: [TodoCategory],
                                   replacements: [String: String]) -> String? {
        guard var id = baseline.first(where: { key($0.name) == key(name) })?.id else { return nil }
        let final = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0.name) })
        var seen = Set<String>()
        while final[id] == nil {
            guard seen.insert(id).inserted, let next = replacements[id] else { return nil }
            id = next
        }
        return final[id]
    }
    public static func applying(to state: TodoState, baseline: [TodoCategory], updated: [TodoCategory],
                                replacements: [String: String]) throws -> TodoState {
        guard state.categories == baseline else { throw TodoFailure.message("分类已被其他操作修改，请重新打开管理分类") }
        var proposed = updated
        for index in proposed.indices {
            proposed[index].name = try validatedName(proposed[index].name)
            if let original = baseline.first(where: { $0.id == proposed[index].id }) {
                proposed[index].colorKey = original.colorKey; proposed[index].legacyName = original.legacyName
            }
        }
        try validate(proposed)
        var items = state.items
        for index in items.indices {
            guard let name = destination(for: items[index].category, baseline: baseline, updated: proposed, replacements: replacements) else {
                throw TodoFailure.message("请选择已删除分类中事项的迁移去向")
            }
            items[index].category = name
        }
        return TodoState(items: items, categories: proposed)
    }
}
