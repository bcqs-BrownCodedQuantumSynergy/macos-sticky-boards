import Foundation
import StickyCore

struct TodoDraft {
    var id = UUID().uuidString.lowercased()
    var title = ""
    var category = "Tasks"
    var scheduledDate = WorkbenchDate.key()
    var policy = false
    var policyProjectKey = ""
    var subtasks: [TodoSubtask] = []
    var newSubtaskTitle = ""
}

extension AppModel {
    var todoCategories: [String] { todoCategoryCatalog.map(\.name) }
    var preferredTodoCategory: String { todoCategoryCatalog.first(where: { $0.name == "Tasks" })?.name ?? todoCategoryCatalog.first?.name ?? "Tasks" }
    func categoryColorKey(_ name: String) -> String { todoCategoryCatalog.first(where: { $0.name == name })?.colorKey ?? name }

    func reloadTodos() {
        do {
            let state = try loadTodoState()
            todos = state.items; todoCategoryCatalog = state.categories
            todoReadFailed = false; todoError = ""
        } catch {
            todoReadFailed = true
            todoError = "读取待办失败，原文件已保留：\(error.localizedDescription)"
        }
    }

    func beginAddingTodo(on day: String) {
        guard !todoReadFailed else { return }
        todoDraft = TodoDraft(category: preferredTodoCategory, scheduledDate: day)
        editingNewTodo = true; todoError = ""; editingTodo = true
    }

    func beginEditingTodo(_ item: TodoItem) {
        var item = item
        item.preserveLegacySubtaskDates()
        todoDraft = TodoDraft(id: item.id, title: item.title, category: item.category, scheduledDate: item.scheduledDate, policy: taskBoards.policyDailyIDs.contains(item.id),
                              policyProjectKey: taskBoards.policyDailyProjects?[item.id] ?? "", subtasks: item.subtasks)
        if todoDraft.policy, taskBoards.policyProjects?[todoDraft.policyProjectKey] == nil { todoDraft.policyProjectKey = "" }
        editingNewTodo = false; todoError = ""; editingTodo = true
    }

    func appendDraftSubtask() {
        let title = RichTaskText.trimmed(todoDraft.newSubtaskTitle)
        guard !RichTaskText.plainText(title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              todoDraft.subtasks.count < 1000 else { return }
        todoDraft.subtasks.append(TodoSubtask(title: title))
        todoDraft.newSubtaskTitle = ""
    }

    func removeDraftSubtask(id: String) {
        todoDraft.subtasks.removeAll { $0.id == id }
    }

    func saveTodo() {
        let title = RichTaskText.trimmed(todoDraft.title)
        guard !RichTaskText.plainText(title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { todoError = "请填写待办事项"; return }
        guard let date = WorkbenchDate.completeDate(todoDraft.scheduledDate) else {
            todoError = "请填写完整的待办日期"; return
        }
        let category: String
        do {
            let input = todoDraft.category.trimmingCharacters(in: .whitespacesAndNewlines)
            category = try TodoCategoryRules.validatedName(input.isEmpty ? preferredTodoCategory : input)
        } catch { todoError = error.localizedDescription; return }
        if todoDraft.policy, !todoDraft.policyProjectKey.isEmpty, taskBoards.policyProjects?[todoDraft.policyProjectKey] == nil {
            todoError = "政策项目已变化，请重新选择"; return
        }
        var draft = todoDraft
        let pending = RichTaskText.trimmed(draft.newSubtaskTitle)
        if !RichTaskText.plainText(pending).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.subtasks.append(TodoSubtask(title: pending)) }
        for index in draft.subtasks.indices { draft.subtasks[index].title = RichTaskText.trimmed(draft.subtasks[index].title) }
        let isNew = editingNewTodo
        guard changeTodos({ items in
            if isNew {
                items.append(TodoItem(id: draft.id, title: title, category: category,
                                      scheduledDate: WorkbenchDate.key(date), subtasks: draft.subtasks))
            } else {
                guard let index = items.firstIndex(where: { $0.id == draft.id }) else {
                    throw TodoFailure.message("这项待办已删除，请重新读取列表")
                }
                items[index].title = title
                items[index].category = category
                items[index].scheduledDate = WorkbenchDate.key(date)
                items[index].subtasks = draft.subtasks
            }
        }) else { return }
        if draft.policy {
            var links = taskBoards.policyDailyProjects ?? [:]
            if draft.policyProjectKey.isEmpty { links.removeValue(forKey: draft.id) }
            else { links[draft.id] = draft.policyProjectKey }
            taskBoards.policyDailyProjects = links.isEmpty ? nil : links
            noteDesktopChange()
        }
        todoToast = isNew ? "待办已添加" : "待办已保存"
        editingTodo = false
        requestCalendarSynchronization()
    }

    func toggleTodoSubtask(parentID: String, subtaskID: String) {
        guard changeTodos({ items in
            guard let parent = items.firstIndex(where: { $0.id == parentID }),
                  let child = items[parent].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
                throw TodoFailure.message("子待办已变化，请重新打开待办")
            }
            items[parent].preserveLegacySubtaskDates()
            let completed = items[parent].subtasks[child].completed
            items[parent].subtasks[child].setCompleted(!completed, at: Date())
        }) else { return }
        todoToast = "子待办状态已保存"
    }

    func toggleTodo(_ item: TodoItem) {
        guard changeTodos({ items in
            guard let index = items.firstIndex(where: { $0.id == item.id }) else {
                throw TodoFailure.message("这项待办已删除，请重新读取列表")
            }
            let completed = !items[index].completed
            let instant = WorkbenchDate.taskCompletionDate(planned: items[index].scheduledDate,
                                                          createdAt: items[index].createdAt, now: Date())
            items[index].completed = completed
            for child in items[index].subtasks.indices {
                items[index].subtasks[child].setCompleted(completed, at: instant)
            }
            items[index].completedAt = completed ? instant : nil
        }) else { return }
        todoToast = "待办状态已保存"
        requestCalendarSynchronization()
    }

    func deleteTodo(_ item: TodoItem) {
        var deleted: TodoItem?
        guard changeTodos({ items in
            deleted = items.first(where: { $0.id == item.id })
            items.removeAll { $0.id == item.id }
        }) else { return }
        lastDeletedTodo = deleted
        todoToast = "待办已删除"
        requestCalendarSynchronization()
    }

    func undoTodoDeletion() {
        guard let item = lastDeletedTodo else { return }
        guard changeTodos({ items in
            if !items.contains(where: { $0.id == item.id }) { items.append(item) }
        }) else { return }
        lastDeletedTodo = nil
        todoToast = "已恢复待办"
        requestCalendarSynchronization()
    }

    func beginManagingTodoCategories() {
        reloadTodos()
        guard !todoReadFailed, !editingTodo, !editingTask else { return }
        managingTodoCategories = true
    }

    func saveTodoCategories(baseline: [TodoCategory], updated: [TodoCategory], replacements: [String: String]) throws {
        _ = try loadTodoState()
        let state = try todoStore.updateCategories(baseline: baseline, updated: updated, replacements: replacements)
        todos = state.items; todoCategoryCatalog = state.categories
        if var deleted = lastDeletedTodo {
            deleted.category = TodoCategoryRules.destination(for: deleted.category, baseline: baseline,
                updated: state.categories, replacements: replacements) ?? preferredTodoCategory
            lastDeletedTodo = deleted
        }
        todoReadFailed = false; todoError = ""; todoToast = "分类已更新"
        managingTodoCategories = false
        persistLocalCache()
        noteDesktopChange()
    }

    private func changeTodos(_ change: (inout [TodoItem]) throws -> Void) -> Bool {
        do {
            _ = try loadTodoState()
            let now = Date()
            _ = try todoStore.update { items in
                try change(&items)
                for index in items.indices { items[index].reconcileSubtaskCompletion(now: now) }
            }
            let state = try todoStore.readState()
            todos = state.items; todoCategoryCatalog = state.categories
            todoError = ""; todoReadFailed = false
            persistLocalCache()
            noteDesktopChange()
            return true
        } catch {
            todoError = "保存待办失败：\(error.localizedDescription)"
            return false
        }
    }
}
