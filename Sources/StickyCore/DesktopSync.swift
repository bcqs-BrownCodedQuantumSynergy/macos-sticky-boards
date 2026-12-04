import Foundation

/// User data shared by Macs. Window geometry, signing and calendar permission stay device-local.
public struct DesktopData: Codable, Equatable {
    public var todos: TodoState
    public var researchOrder: [String]
    public var dailyOrder: [String]
    public var boards: TaskBoards?
    public var subtaskSchemaVersion: Int?
    public func validate() throws {
        guard subtaskSchemaVersion == nil || subtaskSchemaVersion == 1 else { throw TodoFailure.message("子待办同步版本不受支持") }
        try boards?.validate()
        try TodoFileStore.validateState(todos)
        try Self.validateOrder(researchOrder); try Self.validateOrder(dailyOrder)
    }
    public static func validateOrder(_ ids: [String]) throws {
        guard Set(ids).count == ids.count, ids.allSatisfy({ !$0.isEmpty }) else {
            throw TodoFailure.message("排序记录有误，原文件已保留")
        }
    }
    public init(todos: TodoState, researchOrder: [String] = [], dailyOrder: [String] = [], boards: TaskBoards? = nil, subtaskSchemaVersion: Int? = 1) {
        self.todos = todos; self.researchOrder = researchOrder; self.dailyOrder = dailyOrder; self.boards = boards; self.subtaskSchemaVersion = subtaskSchemaVersion
    }
}
public struct DesktopSnapshot: Codable, Equatable {
    public var revision: Int
    public var data: DesktopData?
    public init(revision: Int = 0, data: DesktopData? = nil) { self.revision = revision; self.data = data }
}
public struct DesktopMerge {
    public var local: DesktopData
    public var remote: DesktopData
    public var conflicts: [String]
    public init(local: DesktopData, remote: DesktopData, conflicts: [String]) {
        self.local = local; self.remote = remote; self.conflicts = conflicts
    }
}
public enum DesktopSync {
    /// Missing baseline is a new installation: union local records with the server, never infer deletion.
    public static func merge(base: DesktopData?, local: DesktopData, remote: DesktopData) -> DesktopMerge {
        // Merged parents can finish here before file or HTTP encoding rounds dates to seconds.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        var conflicts = [String]()
        func pick<T: Equatable>(_ b: T?, _ l: T, _ r: T, _ label: String) -> (T, T) {
            if l == r { return (l, l) }
            if let b, l == b { return (r, r) }
            if let b, r == b { return (l, l) }
            conflicts.append(label); return (l, r)
        }
        func subtasks(_ b: [TodoSubtask], _ l: [TodoSubtask], _ r: [TodoSubtask]) -> ([TodoSubtask], [TodoSubtask]) {
            let baseline = Dictionary(uniqueKeysWithValues: b.map { ($0.id, $0) })
            let local = Dictionary(uniqueKeysWithValues: l.map { ($0.id, $0) })
            let remote = Dictionary(uniqueKeysWithValues: r.map { ($0.id, $0) })
            var ids = [String](), seen = Set<String>()
            for value in b + l + r where seen.insert(value.id).inserted { ids.append(value.id) }
            var left = [TodoSubtask](), right = [TodoSubtask]()
            for id in ids {
                let old = baseline[id], a = local[id], z = remote[id]
                if a == z { if let a { left.append(a); right.append(a) }; continue }
                if a == old { if let z { left.append(z); right.append(z) }; continue }
                if z == old { if let a { left.append(a); right.append(a) }; continue }
                if let old, let a, let z {
                    var x = a, y = z
                    (x.title, y.title) = pick(old.title, a.title, z.title, "子待办标题")
                    (x.completed, y.completed) = pick(old.completed, a.completed, z.completed, "子待办完成状态")
                    // Dates describe the chosen completion state. For concurrent
                    // completions, use the earliest recorded completion unless one
                    // device kept the baseline and the other recorded a new date.
                    let date: Date?
                    if a.completedAt == old.completedAt { date = z.completedAt }
                    else if z.completedAt == old.completedAt { date = a.completedAt }
                    else { date = [a.completedAt, z.completedAt].compactMap { $0 }.min() }
                    x.completedAt = x.completed ? date : nil
                    y.completedAt = y.completed ? date : nil
                    left.append(x); right.append(y)
                } else {
                    conflicts.append("子待办删除或内容冲突")
                    if let a { left.append(a) }; if let z { right.append(z) }
                }
            }
            if left.count > 1000 || right.count > 1000 {
                conflicts.append("子待办合并超过1000条，请选择保留本机或云端版本")
                return (l, r)
            }
            return (left, right)
        }
        let bItems = Dictionary(uniqueKeysWithValues: (base?.todos.items ?? []).map { ($0.id, $0) })
        let lItems = Dictionary(uniqueKeysWithValues: local.todos.items.map { ($0.id, $0) })
        let rItems = Dictionary(uniqueKeysWithValues: remote.todos.items.map { ($0.id, $0) })
        var left = [TodoItem](), right = [TodoItem]()
        let ids = Set(bItems.keys).union(lItems.keys).union(rItems.keys).sorted()
        for id in ids {
            let b = bItems[id], l = lItems[id], r = rItems[id]
            if l == r { if let l { left.append(l); right.append(l) }; continue }
            if base == nil {
                if let value = l ?? r {
                    if let l, let r, l != r {
                        conflicts.append("同一日常待办内容不同"); left.append(l); right.append(r)
                    } else { left.append(value); right.append(value) }
                }
                continue
            }
            if l == b { if let r { left.append(r); right.append(r) }; continue }
            if r == b { if let l { left.append(l); right.append(l) }; continue }
            // Keep edits to distinct fields, including title vs completion, on the same item.
            if let b, let l, let r {
                var a = l, z = r
                (a.title, z.title) = pick(b.title, l.title, r.title, "日常待办标题")
                (a.category, z.category) = pick(b.category, l.category, r.category, "日常待办分类")
                (a.scheduledDate, z.scheduledDate) = pick(b.scheduledDate, l.scheduledDate, r.scheduledDate, "日常待办日期")
                (a.subtasks, z.subtasks) = subtasks(b.subtasks, l.subtasks, r.subtasks)
                if !a.subtasks.isEmpty && !z.subtasks.isEmpty {
                    // Child merges determine completion, including two Macs finishing different children.
                    // A common timestamp avoids a false conflict when both sides finish the same parent.
                    let stamp = [l.completedAt, r.completedAt].compactMap { $0 }.max()
                    a.completedAt = stamp; a.completed = stamp != nil
                    z.completedAt = stamp; z.completed = stamp != nil
                } else {
                    let completion = pick(Optional.some(b.completedAt), l.completedAt, r.completedAt, "日常待办完成状态")
                    a.completedAt = completion.0; a.completed = a.completedAt != nil
                    z.completedAt = completion.1; z.completed = z.completedAt != nil
                }
                left.append(a); right.append(z)
            } else {
                conflicts.append("日常待办删除与编辑冲突")
                if let l { left.append(l) }; if let r { right.append(r) }
            }
        }
        // Catalog changes are atomic because rename/removal also migrates item categories.
        let catalogs: ([TodoCategory], [TodoCategory])
        if base == nil {
            var all = remote.todos.categories
            for c in (local.todos.items.isEmpty && local.todos.categories == TodoCategoryRules.defaults ? [] : local.todos.categories) where !all.contains(where: { $0.id == c.id || TodoCategoryRules.key($0.name) == TodoCategoryRules.key(c.name) }) { all.append(c) }
            catalogs = (all, all)
        } else {
            catalogs = pick(base?.todos.categories, local.todos.categories, remote.todos.categories, "分类目录")
        }
        // Preserve categories still referenced by a concurrent edit; never silently reassign a task.
        func state(_ items: [TodoItem], _ catalog: [TodoCategory]) -> TodoState {
            var categories = catalog
            var rewritten = items
            for i in rewritten.indices {
                rewritten[i].reconcileSubtaskCompletion(now: now)
                let name = rewritten[i].category
                if let match = categories.first(where: { TodoCategoryRules.key($0.name) == TodoCategoryRules.key(name) }) {
                    rewritten[i].category = match.name
                } else if let c = (local.todos.categories + remote.todos.categories).first(where: { $0.name == name }) {
                    if categories.contains(where: { $0.id == c.id }) {
                        categories.append(TodoCategory(id: "recovered-" + c.id + "-" + name, name: name, colorKey: c.colorKey))
                    } else { categories.append(c) }
                }
            }
            return TodoState(items: rewritten, categories: categories)
        }
        func order(_ b: [String]?, _ l: [String], _ r: [String], _ label: String) -> ([String], [String]) {
            if base == nil { let combined = r + l.filter { !r.contains($0) }; return (combined, combined) }
            return pick(b, l, r, label)
        }
        let research = order(base?.researchOrder, local.researchOrder, remote.researchOrder, "科研排序")
        let daily = order(base?.dailyOrder, local.dailyOrder, remote.dailyOrder, "日常排序")
        var leftBoards: TaskBoards?, rightBoards: TaskBoards?
        if local.boards != nil || remote.boards != nil || base?.boards != nil {
            let b = base?.boards ?? TaskBoards(), l = local.boards ?? TaskBoards(), r = remote.boards ?? TaskBoards()
            let researchIDs = TaskBoards.mergedMembership(base: b.policyResearchIDs, local: l.policyResearchIDs, remote: r.policyResearchIDs)
            let dailyIDs = TaskBoards.mergedMembership(base: b.policyDailyIDs, local: l.policyDailyIDs, remote: r.policyDailyIDs)
            let policyOrder = order(base == nil ? nil : b.policyOrder, l.policyOrder, r.policyOrder, "政策研究工作排序")
            leftBoards = TaskBoards(policyResearchIDs: researchIDs, policyDailyIDs: dailyIDs, policyOrder: policyOrder.0)
            rightBoards = TaskBoards(policyResearchIDs: researchIDs, policyDailyIDs: dailyIDs, policyOrder: policyOrder.1)
            func mergeMap(_ base: [String: String]?, _ local: [String: String]?, _ remote: [String: String]?, label: String) -> ([String: String]?, [String: String]?) {
                let base = base ?? [:], local = local ?? [:], remote = remote ?? [:]
                var left = [String: String](), right = [String: String]()
                for id in Set(base.keys).union(local.keys).union(remote.keys) {
                    let values = pick(Optional.some(base[id]), local[id], remote[id], label)
                    left[id] = values.0; right[id] = values.1
                }
                return (left.isEmpty ? nil : left, right.isEmpty ? nil : right)
            }
            let dailyLinks = mergeMap(b.policyDailyProjects, l.policyDailyProjects, r.policyDailyProjects, label: "政策研究工作关联")
            leftBoards?.policyDailyProjects = dailyLinks.0; rightBoards?.policyDailyProjects = dailyLinks.1
            let researchLinks = mergeMap(b.policyResearchProjects, l.policyResearchProjects, r.policyResearchProjects, label: "政策研究工作关联")
            leftBoards?.policyResearchProjects = researchLinks.0; rightBoards?.policyResearchProjects = researchLinks.1
            let projects = mergeMap(b.policyProjects, l.policyProjects, r.policyProjects, label: "政策研究工作项目目录")
            leftBoards?.policyProjects = projects.0; rightBoards?.policyProjects = projects.1
            leftBoards?.coalescePolicyProjects(); rightBoards?.coalescePolicyProjects()
        }
        return DesktopMerge(local: DesktopData(todos: state(left, catalogs.0), researchOrder: research.0, dailyOrder: daily.0, boards: leftBoards),
                            remote: DesktopData(todos: state(right, catalogs.1), researchOrder: research.1, dailyOrder: daily.1, boards: rightBoards), conflicts: conflicts)
    }
}
