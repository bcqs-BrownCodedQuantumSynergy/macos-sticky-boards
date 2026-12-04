import Foundation
import StickyCore

@MainActor enum DesktopSyncChecks {
    static func run(client: WorkbenchClient) async throws {
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw TodoFailure.message(message) }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-mac-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let aURL = root.appendingPathComponent("A"), bURL = root.appendingPathComponent("B")
        let a = AppModel(client: client, supportDirectory: aURL)
        a.beginAddingTodo(on: "2026-11-07"); a.todoDraft.title = "Mac A local"; a.saveTodo()
        a.beginAddingTodo(on: "2026-11-08"); a.todoDraft.title = "Second"; a.saveTodo()
        let first = a.todos[0].id, second = a.todos[1].id
        a.moveTodo(first, to: second)
        a.researchTaskOrder = ["research-b", "research-a"]; a.noteDesktopChange()
        await a.synchronizeDesktop()
        try require(a.desktopSyncError.isEmpty && a.desktopLastSync != nil, "Mac A首次上传失败：" + a.desktopSyncError)
        let b = AppModel(client: client, supportDirectory: bURL)
        await b.synchronizeDesktop()
        try require(b.todos.count == 2 && b.dailyTodoOrder == a.dailyTodoOrder && b.researchTaskOrder == a.researchTaskOrder, "新Mac未自动取得待办与两类排序")
        let counts = try await client.desktopState()
        try require(counts.revision == 1, "空新电脑覆盖了云端")
        // Offline A edits title, B completes the same item: distinct fields must merge.
        a.beginEditingTodo(a.todos.first { $0.id == first }!); a.todoDraft.title = "Offline rename"; a.saveTodo()
        b.toggleTodo(b.todos.first { $0.id == first }!)
        await b.synchronizeDesktop()
        let restartedA = AppModel(client: client, supportDirectory: aURL)
        await restartedA.synchronizeDesktop()
        try require(restartedA.desktopSyncError.isEmpty, "离线重启后的独立修改产生冲突：" + restartedA.desktopSyncError)
        try require(restartedA.todos.first { $0.id == first }?.completed == true && restartedA.todos.first { $0.id == first }?.title == "Offline rename", "标题与完成状态未合并")
        await b.synchronizeDesktop()
        // Delete offline; do not resurrect it from a stale copy when another task changes.
        restartedA.deleteTodo(restartedA.todos.first { $0.id == second }!)
        b.beginAddingTodo(on: "2026-11-09"); b.todoDraft.title = "B independent"; b.saveTodo()
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop(); await b.synchronizeDesktop()
        try require(b.todos.count == 2 && !b.todos.contains { $0.id == second }, "并发新增导致删除事项复活")
        let baseline = b.todoCategoryCatalog
        var updated = baseline; updated[0].name = "Expenses"
        try b.saveTodoCategories(baseline: baseline, updated: updated, replacements: [:])
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        try require(restartedA.todoCategoryCatalog == updated, "分类未同步")
        // Same field conflict is explicit, both stored copies survive; remote selection preserves independent changes.
        restartedA.beginEditingTodo(restartedA.todos.first { $0.id == first }!); restartedA.todoDraft.title = "A version"; restartedA.saveTodo()
        b.beginEditingTodo(b.todos.first { $0.id == first }!); b.todoDraft.title = "B version"; b.saveTodo()
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        try require(!restartedA.desktopConflictMessages.isEmpty && restartedA.todos.first { $0.id == first }?.title == "A version", "同字段冲突静默覆盖本机")
        await restartedA.resolveDesktopConflict(useLocal: false)
        try require(restartedA.desktopConflictMessages.isEmpty && restartedA.todos.first { $0.id == first }?.title == "B version", "采用云端冲突失败")
        // Subtasks stay inside their parent and merge independently across Macs.
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        b.todoDraft.newSubtaskTitle = "Child one"; b.appendDraftSubtask()
        b.todoDraft.newSubtaskTitle = "Child two" // Save also accepts a not-yet-added title.
        b.saveTodo()
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        try require(restartedA.todos.first { $0.id == first }!.subtasks.count == 2, "子待办未跨机同步")
        let parentCount = b.todos.count
        restartedA.beginEditingTodo(restartedA.todos.first { $0.id == first }!)
        restartedA.todoDraft.subtasks[0].completed = true; restartedA.saveTodo()
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        b.todoDraft.subtasks[1].title = "Child two renamed"; b.saveTodo()
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop(); await b.synchronizeDesktop()
        let children = b.todos.first { $0.id == first }!.subtasks
        try require(children[0].completed && children[1].title == "Child two renamed" && b.todos.count == parentCount, "子待办并发修改丢失或进入主列表")
        let subtaskRestart = AppModel(client: client, supportDirectory: bURL)
        try require(subtaskRestart.todos.first { $0.id == first }!.subtasks == children, "重启丢失子待办")
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        b.removeDraftSubtask(id: children[0].id); b.editingTodo = false
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        try require(b.todoDraft.subtasks == children, "取消编辑改变已保存子待办")
        b.editingTodo = false
        let parentBeforeToggle = b.todos.first { $0.id == first }!
        let countsBeforeToggle = WorkCalendar.counts(research: b.tasks, daily: b.todos, boards: b.taskBoards)
        b.toggleTodoSubtask(parentID: first, subtaskID: children[0].id)
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        let inlineParent = restartedA.todos.first { $0.id == first }!
        try require(!inlineParent.subtasks[0].completed && inlineParent.subtasks[0].completedAt == nil && inlineParent.completed == parentBeforeToggle.completed && inlineParent.completedAt == parentBeforeToggle.completedAt, "主面板子项勾选未同步或改变父状态")
        try require(WorkCalendar.counts(research: b.tasks, daily: b.todos, boards: b.taskBoards) == countsBeforeToggle, "勾选子项改变日历数量")
        let inlineRestart = AppModel(client: client, supportDirectory: bURL)
        try require(!inlineRestart.todos.first { $0.id == first }!.subtasks[0].completed, "直接勾选子项后重启丢失状态")
        // Completing both children derives the parent and counts both children, across Macs.
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        for i in b.todoDraft.subtasks.indices { b.todoDraft.subtasks[i].setCompleted(true, at: Date()) }
        b.saveTodo()
        try require(b.todos.first { $0.id == first }!.completed, "详情全完成未联动父项")
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        let doneParent = restartedA.todos.first { $0.id == first }!
        try require(doneParent.completed && doneParent.completedAt != nil && doneParent.subtasks.allSatisfy { $0.completedAt != nil }, "父项自动完成未跨机同步")
        let doneCount = WorkCalendar.counts(research: b.tasks, daily: b.todos, boards: b.taskBoards).values.reduce(0) { $0 + $1.daily }
        let oldCount = countsBeforeToggle.values.reduce(0) { $0 + $1.daily }
        try require(doneCount == oldCount + 2, "日历未按已完成子待办计数")
        b.toggleTodoSubtask(parentID: first, subtaskID: children[0].id)
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        let undone = restartedA.todos.first { $0.id == first }!
        try require(!undone.completed && undone.completedAt == nil, "子项恢复未完成未联动父项")
        let undoneCount = WorkCalendar.counts(research: b.tasks, daily: b.todos, boards: b.taskBoards).values.reduce(0) { $0 + $1.daily }
        try require(undoneCount == oldCount + 1, "恢复一个子待办未完成应移除一次计数")
        b.toggleTodo(b.todos.first { $0.id == first }!)
        try require(b.todos.first { $0.id == first }!.subtasks.allSatisfy(\.completed), "父完成框未批量完成子项")
        b.toggleTodo(b.todos.first { $0.id == first }!)
        let reopenedParent = AppModel(client: client, supportDirectory: bURL).todos.first { $0.id == first }!
        try require(!reopenedParent.completed && reopenedParent.subtasks.allSatisfy { !$0.completed }, "重启丢失父子未完成状态")
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        b.toggleTodoSubtask(parentID: first, subtaskID: children[0].id)
        restartedA.toggleTodoSubtask(parentID: first, subtaskID: children[1].id)
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop(); await b.synchronizeDesktop()
        let jointlyDone = b.todos.first { $0.id == first }!
        try require(restartedA.desktopSyncError.isEmpty && b.desktopSyncError.isEmpty && jointlyDone.completed
                    && jointlyDone.subtasks.allSatisfy { $0.completedAt != nil }
                    && jointlyDone == restartedA.todos.first { $0.id == first }, "双机各自完成一个子项的合并或回读失败")
        b.toggleTodo(jointlyDone)
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        // Save a deletion beside a concurrent edit to a different child.
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        b.removeDraftSubtask(id: children[0].id); b.saveTodo()
        restartedA.beginEditingTodo(restartedA.todos.first { $0.id == first }!)
        restartedA.todoDraft.subtasks[1].title = "Remaining child"; restartedA.saveTodo()
        await restartedA.synchronizeDesktop(); await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        let remaining = [TodoSubtask(id: children[1].id, title: "Remaining child")]
        try require(restartedA.todos.first { $0.id == first }?.subtasks == remaining, "同步恢复了已删除子待办或丢失其他子项修改")
        // Deleting the final child keeps the parent and an empty list through restart and sync.
        b.beginEditingTodo(b.todos.first { $0.id == first }!)
        b.removeDraftSubtask(id: children[1].id); b.saveTodo()
        let deletionRestart = AppModel(client: client, supportDirectory: bURL)
        try require(deletionRestart.todos.first { $0.id == first }?.subtasks == [], "重启恢复了已删除子待办")
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        try require(restartedA.todos.first { $0.id == first }?.subtasks == [], "最后一条子待办的删除未同步")
        // CAS prevents a stale writer and identical retry keeps the same revision.
        let remote = try await client.desktopState()
        let retry = try await client.saveDesktopState(remote.data!, revision: 0)
        try require(retry.revision == remote.revision, "响应丢失重试不幂等")
        var stale = remote.data!; stale.researchOrder.reverse()
        do { _ = try await client.saveDesktopState(stale, revision: 0); throw TodoFailure.message("旧版本覆盖了新版本") }
        catch let error as WorkbenchFailure { _ = error }
        // Pending local application recovers after an interrupted journal/todo update.
        var recovery = remote.data!; recovery.dailyOrder.reverse()
        try restartedA.persistDesktopJournal(applying: recovery)
        let recovered = AppModel(client: client, supportDirectory: aURL)
        try require(recovered.dailyTodoOrder == recovery.dailyOrder && !recovered.desktopJournalFailed, "中断恢复丢失排序")
        // Cloud corpus is unchanged by a fresh C with only default categories.
        let c = AppModel(client: client, supportDirectory: root.appendingPathComponent("C"))
        await c.synchronizeDesktop()
        try require(c.todoCategoryCatalog == updated && c.todos.count == 2, "新电脑默认分类重新加入已改名的分类")
        // A decodable but invalid journal must not crash or be overwritten by later local edits.
        let damagedURL = root.appendingPathComponent("Damaged")
        try FileManager.default.createDirectory(at: damagedURL, withIntermediateDirectories: true)
        var invalid = remote.data!; invalid.todos.items.append(invalid.todos.items[0])
        let invalidJournal = DesktopJournal(baseline: invalid, applying: nil, researchOrder: [], dailyOrder: [])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let invalidBytes = try encoder.encode(invalidJournal)
        let journalURL = damagedURL.appendingPathComponent("desktop-sync.json")
        try invalidBytes.write(to: journalURL)
        let damaged = AppModel(client: client, supportDirectory: damagedURL)
        try require(damaged.desktopJournalFailed, "重复编号基线未拒绝")
        damaged.beginAddingTodo(on: "2026-11-10"); damaged.todoDraft.title = "Still offline"; damaged.saveTodo()
        await damaged.synchronizeDesktop()
        try require(damaged.todos.count == 1 && (try Data(contentsOf: journalURL)) == invalidBytes, "损坏日志被后续本机编辑覆盖")
        // Board placement persists without rewriting original item identity or history.
        let beforePolicy = b.todos.first { $0.id == first }!
        b.placePolicy(dailyID: first)
        await b.synchronizeDesktop(); await restartedA.synchronizeDesktop()
        try require(restartedA.taskBoards.policyDailyIDs.contains(first), "政策归属未跨机同步")
        try require(restartedA.desktopBaseline == (try restartedA.desktopData()), "同步状态未比较完整板块元数据")
        try require(restartedA.todos.first { $0.id == first } == beforePolicy, "迁移归属改变事项或完成历史")
        let reopened = AppModel(client: client, supportDirectory: bURL)
        try require(reopened.taskBoards.policyDailyIDs.contains(first), "重启丢失政策归属")
        await reopened.beginAddingWithLatestChoices(policy: true)
        reopened.draft.title = "Generic undated policy"
        reopened.draft.dueDate = ""
        let policyID = reopened.draft.id
        await reopened.saveDraft()
        try require(!reopened.editingTask && reopened.tasks.contains { $0.id == policyID && $0.dueDate.isEmpty }, "无日期政策新增失败：" + reopened.actionError)
        try require(reopened.taskBoards.policyResearchIDs.contains(policyID), "新增政策归属遗漏")
        await reopened.refresh(); await b.refresh()
        try require(b.tasks.contains { $0.id == policyID && $0.dueDate.isEmpty } && b.taskBoards.policyResearchIDs.contains(policyID), "无日期政策及归属未同步")
        reopened.beginEditing(reopened.tasks.first { $0.id == policyID }!)
        reopened.draft.title = "Edited undated policy"
        await reopened.saveDraft()
        try require(!reopened.editingTask && reopened.tasks.first { $0.id == policyID }?.dueDate == "", "政策编辑重新要求日期")
        try require(reopened.policyProjectChoices.isEmpty, "政策项目目录混入理论研究项目")
        try reopened.savePolicyProjects(baseline: [:], updated: ["policy-check":"Independent Policy Project"])
        reopened.beginEditing(reopened.tasks.first { $0.id == policyID }!)
        reopened.draft.projectKey = "policy-check"
        await reopened.saveDraft()
        reopened.beginEditingTodo(reopened.todos.first { $0.id == first }!)
        reopened.todoDraft.policyProjectKey = "policy-check"; reopened.saveTodo()
        await reopened.refresh(); await b.refresh()
        try require(b.taskBoards.policyProjects?["policy-check"] == "Independent Policy Project" &&
                    b.taskBoards.policyResearchProjects?[policyID] == "policy-check" &&
                    b.taskBoards.policyDailyProjects?[first] == "policy-check", "独立政策项目与两种来源关联未同步")
        try reopened.savePolicyProjects(baseline: ["policy-check":"Independent Policy Project"], updated: [:])
        try require(reopened.taskBoards.policyResearchProjects?[policyID] == nil && reopened.taskBoards.policyDailyProjects?[first] == nil, "移除项目未转为无所属项目")
        try require(reopened.tasks.contains { $0.id == policyID } && reopened.todos.contains { $0.id == first }, "移除项目删除了事项")
        reopened.placePolicy(researchID: policyID, enabled: false)
        reopened.beginEditing(reopened.tasks.first { $0.id == policyID }!)
        try require(!reopened.editingPolicy && !reopened.draft.dueDate.isEmpty, "移回理论研究的日期草稿未初始化")
        reopened.draft.projectKey = reopened.projectChoices.first!.id
        await reopened.saveDraft()
        try require(!reopened.editingTask && reopened.tasks.first { $0.id == policyID }?.dueDate == WorkbenchDate.key(reopened.now), "无日期政策移回理论研究保存失败")
        let yesterday = WorkbenchDate.calendar.date(byAdding: .day, value: -1, to: Date())!
        let yesterdayKey = WorkbenchDate.key(yesterday)
        reopened.beginAddingTodo(on: yesterdayKey); reopened.todoDraft.title = "Backfill completion"
        let backfillID = reopened.todoDraft.id; reopened.saveTodo()
        reopened.toggleTodo(reopened.todos.first { $0.id == backfillID }!)
        try require(reopened.todos.first { $0.id == backfillID }?.completedAt.map { WorkbenchDate.key($0) } == yesterdayKey, "模型未按补录日记录完成")
        await reopened.synchronizeDesktop(); await b.synchronizeDesktop()
        try require(b.todos.first { $0.id == backfillID }?.completedAt.map { WorkbenchDate.key($0) } == yesterdayKey, "跨机同步改变补录完成日")
        print("多Mac隔离检查通过：首次拉取、分类与排序、离线重启、独立字段合并、删除、冲突选择、版本竞争、幂等及中断恢复")
    }
}
