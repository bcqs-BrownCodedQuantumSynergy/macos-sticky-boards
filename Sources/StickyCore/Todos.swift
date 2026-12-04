import Foundation

public struct TodoSubtask: Codable, Equatable, Identifiable {
    public let id: String
    public var title: String
    public var completed: Bool
    public var completedAt: Date?

    public init(id: String = UUID().uuidString.lowercased(), title: String, completed: Bool = false, completedAt: Date? = nil) {
        self.id = id; self.title = title; self.completed = completed; self.completedAt = completedAt
    }

    public mutating func setCompleted(_ value: Bool, at instant: Date) {
        guard value != completed else { return }
        completed = value
        completedAt = value ? instant : nil
    }
}

public struct TodoItem: Codable, Equatable, Identifiable {
    public let id: String
    public var title: String
    public var category: String
    public var scheduledDate: String
    public var completed: Bool
    public var completedAt: Date?
    public let createdAt: Date
    public var subtasks: [TodoSubtask]

    public init(id: String = UUID().uuidString.lowercased(), title: String, category: String = "Tasks",
                scheduledDate: String, completed: Bool = false, completedAt: Date? = nil,
                createdAt: Date = Date(), subtasks: [TodoSubtask] = []) {
        self.id = id; self.title = title; self.category = category; self.scheduledDate = scheduledDate
        self.completed = completed; self.completedAt = completedAt; self.createdAt = createdAt; self.subtasks = subtasks
    }

    /// Preserve the calendar attribution of older children before a local edit can clear the parent date.
    public mutating func preserveLegacySubtaskDates() {
        guard let completedAt else { return }
        for index in subtasks.indices where subtasks[index].completed && subtasks[index].completedAt == nil {
            subtasks[index].completedAt = completedAt
        }
    }

    /// Nonempty child lists determine their parent's completion; keep a recorded completion date.
    public mutating func reconcileSubtaskCompletion(now: Date = Date()) {
        guard !subtasks.isEmpty else { return }
        let allDone = subtasks.allSatisfy(\.completed)
        if allDone {
            if !completed || completedAt == nil {
                completedAt = WorkbenchDate.taskCompletionDate(planned: scheduledDate, createdAt: createdAt, now: now)
            }
        } else { completedAt = nil }
        completed = allDone
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, category, scheduledDate, completed, completedAt, createdAt, subtasks
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        category = try c.decode(String.self, forKey: .category)
        scheduledDate = try c.decode(String.self, forKey: .scheduledDate)
        completed = try c.decode(Bool.self, forKey: .completed)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        subtasks = try c.decodeIfPresent([TodoSubtask].self, forKey: .subtasks) ?? []
    }

}

public enum TaskStatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case completed = "已完成"
    case unfinished = "未完成"
    public var id: String { rawValue }

    public func includes(completed: Bool) -> Bool {
        switch self {
        case .all: return true
        case .completed: return completed
        case .unfinished: return !completed
        }
    }
}

public enum TodoScope: String, CaseIterable, Identifiable {
    case day = "当前"
    case unfinished = "全部未完成"
    case all = "全部"
    public var id: String { rawValue }
}

public enum TodoList {
    public static let suggestedCategories = TodoCategoryRules.defaultNames

    public static func items(_ items: [TodoItem], on day: String? = nil,
                             category: String = "", status: TaskStatusFilter = .all) -> [TodoItem] {
        self.items(items, on: day ?? "", scope: day == nil ? .all : .day, category: category, status: status)
    }

    public static func items(_ items: [TodoItem], on day: String, scope: TodoScope,
                             category: String = "", status: TaskStatusFilter = .all) -> [TodoItem] {
        sorted(items.filter { item in
            guard status.includes(completed: item.completed) else { return false }
            guard category.isEmpty || item.category == category else { return false }
            switch scope {
            case .day: return item.scheduledDate == day
            case .unfinished: return !item.completed
            case .all: return true
            }
        })
    }

    public static func overdue(_ items: [TodoItem], before day: String, category: String = "") -> [TodoItem] {
        sorted(items.filter {
            !$0.completed && $0.scheduledDate < day && (category.isEmpty || $0.category == category)
        })
    }

    private static func sorted(_ items: [TodoItem]) -> [TodoItem] {
        items.sorted {
            if $0.completed != $1.completed { return !$0.completed }
            if $0.completed, $0.completedAt != $1.completedAt {
                return ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
            }
            if $0.scheduledDate != $1.scheduledDate { return $0.scheduledDate < $1.scheduledDate }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id < $1.id
        }
    }
}

public enum TodoFailure: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

/// Local daily work keeps its own records; the work calendar combines completion counts.
public struct TodoFileStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    private struct Document: Codable {
        var version = 1
        var items: [TodoItem]
        var categories: [TodoCategory]?
    }

    public func read() throws -> [TodoItem] {
        try readState().items
    }

    public func readState() throws -> TodoState { try load().state }

    public func migrateCategories() throws -> TodoState {
        let loaded = try load()
        if loaded.needsMigration { try write(loaded.state) }
        return loaded.state
    }
    public func restoreIfMissing(_ state: TodoState) throws -> TodoState {
        if FileManager.default.fileExists(atPath: url.path) { return try migrateCategories() }
        try write(state); return try readState()
    }

    private func load() throws -> (state: TodoState, needsMigration: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (TodoState(items: [], categories: TodoCategoryRules.defaults), false)
        }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(Document.self, from: Data(contentsOf: url))
        guard document.version == 1 else { throw TodoFailure.message("待办文件版本不受支持，请保留原文件") }
        try Self.validateItems(document.items)
        guard let categories = document.categories else {
            return (TodoCategoryRules.initialState(items: document.items), true)
        }
        try TodoCategoryRules.validate(categories)
        guard document.items.allSatisfy({ item in categories.contains { $0.name == item.category } }) else {
            throw TodoFailure.message("待办引用的分类不存在，请保留原文件并核对")
        }
        return (TodoState(items: document.items, categories: categories), false)
    }

    @discardableResult public func update(_ change: (inout [TodoItem]) throws -> Void) throws -> [TodoItem] {
        // Read every mutation so an unreadable file is preserved and unrelated items survive edits.
        var state = try readState()
        try change(&state.items)
        for index in state.items.indices {
            let name = try TodoCategoryRules.validatedName(state.items[index].category)
            if let category = state.categories.first(where: { TodoCategoryRules.key($0.name) == TodoCategoryRules.key(name) }) {
                state.items[index].category = category.name
            } else {
                state.categories.append(TodoCategory(name: name))
                state.items[index].category = name
            }
        }
        try write(state)
        return try read()
    }

    public func updateCategories(baseline: [TodoCategory], updated: [TodoCategory], replacements: [String: String]) throws -> TodoState {
        let state = try TodoCategoryRules.applying(to: readState(), baseline: baseline, updated: updated, replacements: replacements)
        try write(state)
        return try readState()
    }

    public func replace(_ state: TodoState) throws { try write(state) }

    private func write(_ state: TodoState) throws {
        try Self.validateState(state)
        guard state.items.allSatisfy({ item in state.categories.contains { $0.name == item.category } }) else {
            throw TodoFailure.message("待办引用的分类不存在，请保留原文件并核对")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(Document(items: state.items, categories: state.categories))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try bytes.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func validateState(_ state: TodoState) throws {
        try validateItems(state.items)
        try TodoCategoryRules.validate(state.categories)
        guard state.items.allSatisfy({ item in state.categories.contains { $0.name == item.category } }) else {
            throw TodoFailure.message("待办引用的分类不存在，请保留原文件并核对")
        }
    }
    private static func validateItems(_ items: [TodoItem]) throws {
        guard Set(items.map(\.id)).count == items.count else { throw TodoFailure.message("待办文件存在重复编号") }
        for item in items {
            guard item.subtasks.count <= 1000,
                  Set(item.subtasks.map(\.id)).count == item.subtasks.count,
                  item.subtasks.allSatisfy({ !$0.id.isEmpty && !RichTaskText.plainText($0.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.title.count <= 10000 && ($0.completed || $0.completedAt == nil) }) else {
                throw TodoFailure.message("子待办内容或编号有误，请核对后保存")
            }
            guard !item.id.isEmpty, !RichTaskText.plainText(item.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let date = WorkbenchDate.completeDate(item.scheduledDate),
                  WorkbenchDate.key(date) == item.scheduledDate,
                  item.completed == (item.completedAt != nil) else {
                throw TodoFailure.message("待办内容或日期有误，请保留原文件并核对")
            }
        }
    }
}
