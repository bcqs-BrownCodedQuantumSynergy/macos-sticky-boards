import Foundation
import EventKit
import AppKit
import StickyCore

/// Exercises the production model against a disposable, explicitly selected local service.
@MainActor enum OfflineChecks {
    private static func require(_ value: Bool, _ message: String) throws {
        if !value { throw WorkbenchFailure.message(message) }
    }
    private static func checkNativeCalendarGrid() throws {
        let saturday = WorkbenchDate.completeDate("2026-11-21")!
        let sunday = WorkbenchDate.completeDate("2026-11-22")!
        let weeks = DeliveryCalendar.weeks(through: saturday)
        let grid = CalendarGridDrawingView()
        var pressed: String?
        grid.onSelect = { pressed = $0 }
        grid.update(weeks: weeks, counts: ["2026-11-21": WorkDayCounts(daily: 2)], category: .daily, selected: nil)
        try require(grid.frame.width == 794 && grid.frame.height == 126, "原生日历尺寸变化")
        for (column, week) in weeks.enumerated() {
            for (row, day) in week.enumerated() {
                let point = NSPoint(x: CGFloat(column) * 15 + 7, y: 23 + CGFloat(row) * 15)
                try require(grid.day(at: point) == day, "原生日历日期命中有误")
            }
        }
        try require(grid.day(at: NSPoint(x: 14, y: 20)) == nil && grid.day(at: NSPoint(x: 7, y: 5)) == nil, "原生日历间隙误点击")
        let elements = grid.accessibilityChildren()!.compactMap { $0 as? NSAccessibilityElement }
        guard let button = elements.first(where: { $0.accessibilityLabel() == "2026-11-21 · 事务性工作 2 项" }) else {
            throw WorkbenchFailure.message("原生日历缺少日期辅助功能按钮")
        }
        try require(button.accessibilityPerformPress() && pressed == "2026-11-21", "原生日历辅助功能点击失败")
        try require(button.isAccessibilitySelected() && button.isAccessibilityEnabled(), "原生日历选中或启用属性丢失")
        let next = DeliveryCalendar.weeks(through: sunday)
        grid.update(weeks: next, counts: [:], category: .research, selected: pressed)
        try require(grid.rect(for: "2026-11-22") != nil && grid.rect(for: weeks[0][0]) == nil, "跨周日期映射未更新")
        try require(grid.label(for: "2026-11-21") == "2026-11-21 · 理论研究工作 0 项", "分类切换未更新日期说明")
        print("原生日历检查通过：371个日期命中、间隙、辅助功能点击、分类与跨周更新")
    }

    static func runLLMMock(baseURL: URL) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-boards-llm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AppModel(supportDirectory: dir, syncMode: .localOnly)
        let client = LLMClient()

        // 1. OpenAI-compatible extraction (with server forcing response_format 400 fallback retry)
        let openAISettings = LLMSettings(
            provider: .custom,
            endpointURL: baseURL.appendingPathComponent("v1/chat/completions").absoluteString,
            model: "mock-openai-model",
            timeoutSeconds: 15
        )
        let ping = try await client.testConnection(settings: openAISettings, apiKey: "mock-key")
        try require(ping == "OK", "OpenAI mock ping mismatch")
        let ctx = model.buildLLMExtractionContext(
            for: "下周二上午9:30在302会议室召开课题中期汇报会，请准备15分钟PPT、打印6份摘要。"
        )
        let extracted = try await client.extractTasks(context: ctx, settings: openAISettings, apiKey: "mock-key")
        try require(extracted.items.count == 2, "Expected 2 extracted items from OpenAI mock")
        let committed = try model.commitExtractedItems(extracted.items, createPrepTodosForResearch: true)
        try require(committed == 2, "Expected 2 committed items")

        // Verify disk reload preserves new topic project, Board 1 task, companion prep subtasks, Board 3 subtasks
        let reopened = AppModel(supportDirectory: dir, syncMode: .localOnly)
        try require(reopened.tasks.count == 1, "Board 1 extracted task did not persist")
        try require(reopened.localProjects.contains(where: { $0.name == "课题中期汇报" }), "Suggested topic project did not persist")
        try require(reopened.todos.count == 2, "Expected daily item plus companion research prep checklist")
        try require(reopened.todos.contains(where: { $0.subtasks.count == 2 }), "Prep steps did not persist as TodoSubtask items")

        // 2. Native Anthropic Messages API wire format
        let anthropicSettings = LLMSettings(
            provider: .anthropic,
            endpointURL: baseURL.appendingPathComponent("v1/messages").absoluteString,
            model: "mock-claude-model",
            timeoutSeconds: 15
        )
        let claudePing = try await client.testConnection(settings: anthropicSettings, apiKey: "mock-anthropic-key")
        try require(claudePing == "OK", "Anthropic mock ping mismatch")
        let claudeExtracted = try await client.extractTasks(context: ctx, settings: anthropicSettings, apiKey: "mock-anthropic-key")
        try require(claudeExtracted.items.count == 1, "Anthropic mock extraction count mismatch")
        print("LLM mock integration passed: OpenAI fallback retry, Anthropic wire format, topic suggestion, prep subtasks persistence")
    }

    static func runLocalOnly() async throws {
        try checkNativeCalendarGrid()
        try checkRichTextEditorAndFonts()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-boards-local-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AppModel(supportDirectory: dir, syncMode: .localOnly)
        try require(model.syncMode == .localOnly, "Default open-source mode must be localOnly")
        try require(!model.calendarSync.settings.enabled, "Calendar sync must stay disabled by default")
        try require(model.addLocalProject(named: "Roadmap") == nil, "Adding local project failed")
        model.beginAdding(policy: false)
        model.draft.title = "Draft **v0.1** *outline*"
        await model.saveDraft()
        try require(model.tasks.count == 1, "Local task save failed")
        if let first = model.tasks.first {
            await model.toggleCompletion(first)
        }
        try require(model.tasks.first?.completed == true, "Local task completion failed")
        model.beginAddingTodo(on: WorkbenchDate.key())
        model.todoDraft.title = "Prepare **release** notes"
        model.saveTodo()
        try require(model.todos.count == 1, "Local daily todo save failed")
        await model.refresh()
        try require(model.storeError.isEmpty && model.sourceError.isEmpty, "Local refresh should emit no remote errors")
        // Verify applying occupational templates preserves tasks while updating board config, starter projects
        guard let engineer = BoardTemplateCatalog.template(id: "engineer") else {
            throw WorkbenchFailure.message("Missing engineer template")
        }
        try require(model.saveBoardPreferences(engineer.boardsZH) == nil, "Applying engineer template failed")
        let added = model.appendLocalProjectsIfMissing(engineer.starterProjectsZH)
        try require(added == engineer.starterProjectsZH.count, "Starter projects should be appended cleanly")
        try require(model.appendLocalProjectsIfMissing(engineer.starterProjectsZH) == 0, "Duplicate starter projects must be skipped")
        try require(model.tasks.count == 1 && model.todos.count == 1, "Applying a template must preserve existing tasks")
        print("Local-only app verification passed: boards, templates, tasks, daily todos, rich typography, calendar heatmap")
    }

    static func run(client: WorkbenchClient) async throws {
        try checkNativeCalendarGrid()
        try checkRichTextEditorAndFonts()
        try await MidnightChecks.run(client: client)
        try require(CalendarGateway.shouldRequestAccess(for: .notDetermined), "首次日历访问未允许请求")
        try require(!CalendarGateway.shouldRequestAccess(for: .denied), "已拒绝访问仍重复申请")
        try require(!CalendarGateway.shouldRequestAccess(for: .restricted), "受限访问仍重复申请")
        try require(!CalendarGateway.shouldRequestAccess(for: .authorized), "已授权访问仍重复申请")
        if #available(macOS 14, *) {
            try require(!CalendarGateway.shouldRequestAccess(for: .fullAccess), "完全访问已授权仍重复申请")
            try require(CalendarGateway.shouldRequestAccess(for: .writeOnly), "未允许用户主动升级为完整访问")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-offline-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await client.snapshot(), original = try await client.deliveries()
        guard let old = original.tasks.first else { throw WorkbenchFailure.message("隔离检查缺少原任务") }
        try JSONEncoder().encode(StickyCache(snapshot: source, deliveries: original, fetchedAt: Date()))
            .write(to: directory.appendingPathComponent("workbench-cache.json"))
        let model = AppModel(client: client, supportDirectory: directory)
        try checkFinishedProjectChoices(model)
        let opening = Task { await model.beginAddingWithLatestChoices() }
        await Task.yield()
        try require(model.editingTask, "已有缓存时新增表单仍等待网络目录")
        let cachedDraftID = model.draft.id
        model.draft.title = "目录刷新期间输入"
        await opening.value
        try require(model.draft.id == cachedDraftID && model.draft.title == "目录刷新期间输入",
                    "后台目录刷新覆盖了正在填写的草稿")
        model.editingTask = false
        model.snapshot = nil
        await model.beginAddingWithLatestChoices()
        try require(model.editingTask && model.projectChoices.contains { $0.id == "events/fixture-event" },
                    "新增待办未读取最新会议征稿目录")
        model.editingTask = false
        try checkSyncIndicator(model)
        model.networkOnline = false
        await model.refresh()
        try require(model.tasks.count == original.tasks.count, "离线启动未显示原任务")
        await model.beginAddingWithLatestChoices()
        model.draft.projectKey = "events/fixture-event"; model.draft.title = "离线新事项"
        await model.saveDraft()
        try checkSyncIndicator(model)
        let newID = model.draft.id
        guard let added = model.tasks.first(where: { $0.id == newID }) else { throw WorkbenchFailure.message("离线新增未保存") }
        try require(added.projectKey == "events/fixture-event", "离线新增丢失会议征稿关联")
        await model.toggleCompletion(added)
        model.beginEditing(old); model.draft.title = "离线编辑原任务"
        await model.saveDraft()
        model.beginAddingTodo(on: WorkbenchDate.key()); model.todoDraft.title = "离线日常事项"; model.saveTodo()
        try require(model.todos.count == 1, "离线日常事项未保存")
        try FileManager.default.removeItem(at: directory.appendingPathComponent("todos.json"))
        model.beginAddingTodo(on: WorkbenchDate.key()); model.todoDraft.title = "缺文件时新增"; model.saveTodo()
        try require(model.todos.count == 2, "运行中主文件缺失导致旧事项被新事项覆盖")
        let temporary = model.todos.first { $0.title == "缺文件时新增" }!
        try FileManager.default.removeItem(at: directory.appendingPathComponent("todos.json"))
        model.deleteTodo(temporary)
        try require(model.todos.count == 1 && model.todos[0].title == "离线日常事项", "缺文件时删除影响其他事项")
        try require(try await client.deliveries() == original, "离线操作写入了服务器")
        // A previous day's offline completion remains on that actual date when the network returns.
        _ = try model.researchStore.update { state in
            var done = state.visible.tasks.first { $0.id == newID }!
            done.completedAt = "2026-11-03T17:30:00Z"; state.saveLocal(done)
        }
        let cachedModel = AppModel(client: client, supportDirectory: directory)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("research-tasks.json"))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("todos.json"))
        let restarted = AppModel(client: client, supportDirectory: directory)
        try require(cachedModel.researchState == restarted.researchState, "镜像缺失时未保留缓存中的待同步内容")
        restarted.networkOnline = false
        try require(restarted.researchState?.pending.count == 2 && restarted.todos.count == 1, "重启丢失本机更改")
        try require(DeliveryCalendar.counts(in: restarted.tasks)["2026-11-04"] == 1, "离线完成日期计数有误")
        let project = ProjectChoice(name: old.projectName, type: old.projectType, recordID: old.projectID)
        let moved = DeliveryDraft(id: old.id, title: old.title, projectKey: old.projectKey, dueDate: "2026-12-10")
        _ = try await client.upsert(moved, project: project, revision: original.revision)
        restarted.networkOnline = true
        await restarted.refresh()
        let synced = try await client.deliveries()
        try require(restarted.researchState?.pending.isEmpty == true, "联网时未清理已核验的更改")
        try require(synced.tasks.first { $0.id == old.id }?.title == "离线编辑原任务"
                    && synced.tasks.first { $0.id == old.id }?.dueDate == moved.dueDate, "两端不同字段合并失败")
        try require(synced.tasks.first { $0.id == newID }?.completionDay == "2026-11-04", "联网改变了实际完成日期")
        // Emulate a submitted request whose response was lost before local acknowledgement.
        var lost = synced.tasks.first { $0.id == old.id }!; lost.title = "响应遗失但已提交"
        _ = try restarted.researchStore.update { $0.saveLocal(lost) }
        let written = try await client.synchronize(lost, revision: synced.revision)
        await restarted.refresh()
        try require(restarted.researchState?.pending.isEmpty == true, "响应遗失重试未识别已提交内容")
        try require(try await client.deliveries().revision == written.revision, "响应遗失重试产生多余写入")
        let beforeConflict = try await client.deliveries()
        var local = beforeConflict.tasks.first { $0.id == old.id }!; local.title = "本机冲突内容"
        _ = try restarted.researchStore.update { $0.saveLocal(local) }
        var remote = local; remote.title = "远端冲突内容"
        _ = try await client.synchronize(remote, revision: beforeConflict.revision)
        await restarted.refresh()
        try require(restarted.researchState?.pending.count == 1 && restarted.syncConflicts.count == 1, "两端冲突未保留本机记录")
        try require(restarted.tasks.first { $0.id == old.id }?.title == local.title, "冲突丢失本机内容")
        try require(try await client.deliveries().tasks.first { $0.id == old.id }?.title == remote.title, "冲突覆盖了远端内容")
        let deleting = restarted.tasks.first { $0.id == newID }!
        restarted.networkOnline = false
        restarted.deleteResearchTask(deleting)
        let deleteRestart = AppModel(client: client, supportDirectory: directory)
        try require(!deleteRestart.tasks.contains { $0.id == newID }, "离线删除的研究待办在重启时重新出现")
        try require(try await client.deliveries().tasks.contains { $0.id == newID }, "离线删除提前修改了工作台")
        deleteRestart.networkOnline = true
        await deleteRestart.refresh()
        let deleteReadback = try await client.deliveries()
        try require(!deleteReadback.tasks.contains { $0.id == newID }
                    && deleteReadback.tasks.first { $0.id == old.id }?.title == remote.title
                    && deleteRestart.researchState?.pending.contains { $0.id == newID } == false,
                    "研究待办删除回读失败或影响其他任务")
        let badFile = directory.appendingPathComponent("research-tasks.json"), broken = Data("{broken".utf8)
        try broken.write(to: badFile)
        let damaged = AppModel(client: client, supportDirectory: directory)
        try require(damaged.researchReadFailed && (try Data(contentsOf: badFile)) == broken, "损坏文件未受保护")
        print("离线集成通过：本机新增编辑与完成、重启读取、联网合并、实际完成日期、响应遗失重试、冲突及损坏保护")
    }

    private static func checkFinishedProjectChoices(_ model: AppModel) throws {
        let original = model.snapshot
        defer { model.snapshot = original; model.editingTask = false }
        func snapshot(_ active: Bool) throws -> WorkbenchSnapshot {
            try WorkbenchSnapshot.decode(JSONSerialization.data(withJSONObject: ["ok": true, "data": [
                "projects": [
                    ["id": "active-project", "fields": ["项目名称": "在研项目", "进度": active ? "进行中" : "已完成"]],
                    ["id": "finished-project", "fields": ["项目名称": "完成项目", "进度": "已完成"]]
                ],
                "papers": [
                    ["id": "active-paper", "fields": ["标题": "在研论文", "状态": active ? "起草中" : "已接收"]],
                    ["id": "accepted-paper", "fields": ["标题": "接收论文", "状态": "已接收"]],
                    ["id": "finished-report", "fields": ["标题": "报告已有结果", "状态": "已有结果"]]
                ], "events": [
                    ["id": "active-event", "fields": ["名称": "会议与期刊征稿", "状态": active ? "进行中" : "已结束"]],
                    ["id": "finished-event", "fields": ["名称": "已反馈征稿", "工作进度": "结果已反馈"]],
                    ["id": "expired-event", "fields": ["名称": "已截止征稿", "状态": "已截止"]],
                    ["id": "removed-event", "fields": ["名称": "已剔除征稿", "状态": "已剔除"]]
                ], "reviews": [
                    ["id": "active-review", "fields": ["标题": "在审稿件", "状态": active ? "审稿中" : "已完成"]],
                    ["id": "finished-review", "fields": ["标题": "已完成审稿", "状态": "已完成"]],
                    ["id": "declined-review", "fields": ["标题": "已拒邀审稿", "状态": "已拒邀"]]
                ]
            ]]))
        }
        model.snapshot = try snapshot(true)
        model.beginAdding()
        try require(model.projectChoices.map(\.id) == ["projects/active-project", "papers/active-paper", "events/active-event", "reviews/active-review"],
                    "新增待办仍列出已完成或已接收记录")
        let archived = DeliveryTask(id: "old", title: "原有待办", projectID: "accepted-paper",
            projectType: "papers", projectName: "接收论文", dueDate: "2026-11-06")
        model.beginEditing(archived)
        try require(model.projectChoices.contains { $0.id == archived.projectKey }, "原有待办编辑丢失已完成项目")
        try require(model.projectChoices.count == 5, "编辑原待办时混入其他已完成项目")
        let event = DeliveryTask(id: "event-task", title: "征稿摘要", projectID: "active-event",
            projectType: "events", projectName: "旧征稿名称", dueDate: "2026-11-06")
        try require(model.projectName(for: event) == "会议与期刊征稿", "征稿关联未读取所属目录名称")
        let historicalEvent = DeliveryTask(id: "old-event", title: "历史征稿待办", projectID: "finished-event",
            projectType: "events", projectName: "已反馈征稿", dueDate: "2026-11-06")
        model.beginEditing(historicalEvent)
        try require(model.projectChoices.contains { $0.id == historicalEvent.projectKey }, "编辑历史待办丢失原征稿关联")
        let review = DeliveryTask(id: "review-task", title: "完成审稿意见", projectID: "active-review",
            projectType: "reviews", projectName: "旧审稿名称", dueDate: "2026-11-06")
        try require(model.projectName(for: review) == "在审稿件", "审稿关联未读取所属目录名称")
        let historicalReview = DeliveryTask(id: "old-review", title: "历史审稿待办", projectID: "finished-review",
            projectType: "reviews", projectName: "已完成审稿", dueDate: "2026-11-06")
        model.beginEditing(historicalReview)
        try require(model.projectChoices.contains { $0.id == historicalReview.projectKey }, "编辑历史待办丢失原审稿关联")
        model.beginAdding()
        try require(model.projectChoices.count == 4 && model.draft.projectKey == "projects/active-project",
                    "编辑已完成项目的待办影响新建选项")
        model.snapshot = try snapshot(false)
        model.beginEditing(archived)
        model.beginAdding()
        try require(model.projectChoices.isEmpty && !model.actionError.isEmpty, "全部完成时仍可新建关联待办")
    }

    private static func checkSyncIndicator(_ model: AppModel) throws {
        let calendar = model.calendarSync
        let oldBaseline = model.desktopBaseline, oldDesktopSync = model.desktopLastSync
        let oldDesktopError = model.desktopSyncError
        let oldNetwork = model.networkOnline, oldConnected = model.connected
        let oldSourceError = model.sourceError, oldStoreError = model.storeError
        let oldRefreshing = model.refreshing, oldTodos = model.todos
        let oldCalendarConnected = calendar.connected, oldCalendarSyncing = calendar.isSyncing
        let oldCalendarError = calendar.error, oldSynchronized = calendar.lastSynchronizedLocalTasks
        defer {
            model.desktopBaseline = oldBaseline; model.desktopLastSync = oldDesktopSync; model.desktopSyncError = oldDesktopError
            model.networkOnline = oldNetwork; model.connected = oldConnected
            model.sourceError = oldSourceError; model.storeError = oldStoreError
            model.refreshing = oldRefreshing; model.todos = oldTodos
            calendar.connected = oldCalendarConnected; calendar.isSyncing = oldCalendarSyncing
            calendar.error = oldCalendarError; calendar.lastSynchronizedLocalTasks = oldSynchronized
        }
        try require(!model.internetSyncSucceeded, "未完成同步时图标误报成功")
        model.networkOnline = true; model.connected = true
        model.sourceError = ""; model.storeError = ""; model.refreshing = false
        calendar.connected = true; calendar.isSyncing = false; calendar.error = ""
        calendar.lastSynchronizedLocalTasks = model.currentSynchronizationTasks
        model.desktopBaseline = DesktopData(todos: TodoState(items: model.todos.sorted { $0.id < $1.id }, categories: model.todoCategoryCatalog), researchOrder: model.researchTaskOrder, dailyOrder: model.dailyTodoOrder, boards: model.taskBoards)
        model.desktopLastSync = Date(); model.desktopSyncError = ""
        let allResearchSynced = model.researchState?.pending.isEmpty == true
        try require(model.internetSyncSucceeded == allResearchSynced, "待同步科研更改未阻止绿标")
        if allResearchSynced {
            let savedBoards = model.taskBoards
            model.taskBoards.policyProjects = ["pending-project":"Pending Project"]
            try require(!model.internetSyncSucceeded, "未同步政策项目仍显示绿标")
            model.taskBoards = savedBoards
        }
        model.networkOnline = false
        try require(!model.internetSyncSucceeded, "离线时图标误报成功")
        model.networkOnline = true; calendar.error = "快照发布失败"
        try require(!model.internetSyncSucceeded, "同步错误时图标误报成功")
        calendar.error = ""; calendar.isSyncing = true
        try require(!model.internetSyncSucceeded, "同步进行中图标误报成功")
        calendar.isSyncing = false; model.refreshing = true
        try require(!model.internetSyncSucceeded, "工作台同步进行中图标误报成功")
        model.refreshing = false; calendar.lastSynchronizedLocalTasks = nil
        try require(!model.internetSyncSucceeded, "仅网络连接成功就出现绿标")
        guard allResearchSynced else { return }
        calendar.lastSynchronizedLocalTasks = model.currentSynchronizationTasks
        model.desktopBaseline = DesktopData(todos: TodoState(items: model.todos.sorted { $0.id < $1.id }, categories: model.todoCategoryCatalog), researchOrder: model.researchTaskOrder, dailyOrder: model.dailyTodoOrder, boards: model.taskBoards)
        model.desktopLastSync = Date(); model.desktopSyncError = ""
        model.todos.append(TodoItem(id: "sync-status-check", title: "同步状态临时事项", category: "Other", scheduledDate: "2026-11-05"))
        try require(!model.internetSyncSucceeded, "新增日常待办没有切换灰标")
        calendar.lastSynchronizedLocalTasks = model.currentSynchronizationTasks
        model.desktopBaseline = DesktopData(todos: TodoState(items: model.todos.sorted { $0.id < $1.id }, categories: model.todoCategoryCatalog), researchOrder: model.researchTaskOrder, dailyOrder: model.dailyTodoOrder, boards: model.taskBoards)
        model.desktopLastSync = Date(); model.desktopSyncError = ""
        try require(model.internetSyncSucceeded, "同步完成未切换绿标")
        model.todos[model.todos.count - 1].completed = true
        try require(!model.internetSyncSucceeded, "日常完成状态变更没有切换灰标")
        calendar.lastSynchronizedLocalTasks = model.currentSynchronizationTasks
        model.desktopBaseline = DesktopData(todos: TodoState(items: model.todos.sorted { $0.id < $1.id }, categories: model.todoCategoryCatalog), researchOrder: model.researchTaskOrder, dailyOrder: model.dailyTodoOrder, boards: model.taskBoards)
        model.desktopLastSync = Date(); model.desktopSyncError = ""
        model.todos.removeLast()
        try require(!model.internetSyncSucceeded, "删除事项没有切换灰标")
        calendar.lastSynchronizedLocalTasks = model.currentSynchronizationTasks
        model.desktopBaseline = DesktopData(todos: TodoState(items: model.todos.sorted { $0.id < $1.id }, categories: model.todoCategoryCatalog), researchOrder: model.researchTaskOrder, dailyOrder: model.dailyTodoOrder, boards: model.taskBoards)
        model.desktopLastSync = Date(); model.desktopSyncError = ""
        try require(model.internetSyncSucceeded, "最新本机状态已同步仍未恢复绿标")
        print("同步图标检查通过：初始等待、离线、同步中、发布错误及两类待办更改")
    }

    private static func checkRichTextEditorAndFonts() throws {
        let sample = "修改 **Nature 2026** *理论研究* ***加急***"
        let ns = StickyFont.nsAttributed(sample, size: 12, color: .labelColor)
        try require(StickyFont.serialize(ns) == sample, "NSAttributedString 富文本序列化往返不一致")
        let storage = NSTextStorage(attributedString: StickyFont.nsAttributed("测试 ABC 123", size: 12, color: .labelColor))
        let target = NSRange(location: 3, length: 3)
        StickyFont.applyStyle(bold: true, italic: false, size: 12, color: .labelColor, to: storage, in: target)
        try require(StickyFont.serialize(storage) == "测试 **ABC** 123", "局部加粗结果不符")
        StickyFont.applyStyle(bold: true, italic: true, size: 12, color: .labelColor, to: storage, in: target)
        try require(StickyFont.serialize(storage) == "测试 ***ABC*** 123", "局部粗斜结果不符")
        StickyFont.applyStyle(bold: false, italic: true, size: 12, color: .labelColor, to: storage, in: target)
        try require(StickyFont.serialize(storage) == "测试 *ABC* 123", "取消加粗保留斜体不符")
        var sizeLocked = true
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length), options: []) { value, _, _ in
            if let font = value as? NSFont {
                let expected = StickyFont.expectedFontSize(for: font, baseSize: 12)
                if abs(font.pointSize - expected) > 0.02 { sizeLocked = false }
            }
        }
        try require(sizeLocked, "富文本字号未锁定")
        if NSFont(name: StickyFont.regularName, size: 12) != nil {
            try require(StickyFont.cjkNSFont(12).fontName == StickyFont.regularName, "中文字体未使用思源宋体常规")
            try require(StickyFont.cjkNSFont(12, bold: true).fontName == StickyFont.boldName, "加粗中文字体未使用思源宋体 SemiBold")
            try require(StickyFont.isBold(StickyFont.cjkNSFont(12, bold: true)), "思源宋体 SemiBold 未识别为加粗")
        }
        let latin = StickyFont.latinNSFont(12)
        if NSFont(name: StickyFont.latinRegularName, size: 12) != nil {
            try require(latin.fontName == StickyFont.latinRegularName, "数字英文字体未使用 Latin Modern Roman")
            try require(StickyFont.latinNSFont(12, bold: true).fontName == StickyFont.latinBoldName, "加粗英文字体未使用 Latin Modern Roman Bold")
            try require(StickyFont.latinNSFont(12, italic: true).fontName == StickyFont.latinItalicName, "斜体英文字体未使用 Latin Modern Roman Italic")
            try require(StickyFont.latinNSFont(12, bold: true, italic: true).fontName == StickyFont.latinBoldItalicName, "粗斜英文字体未使用 Latin Modern Roman BoldItalic")
            try require(abs(StickyFont.latinNSFont(12, opticallyScaled: true).pointSize - 12 * StickyFont.latinOpticalScale) < 0.02, "英文数字光学字号比例未生效")
            try require(StickyFont.usesLatinFont(for: "A") && StickyFont.usesLatinFont(for: "7") && !StickyFont.usesLatinFont(for: "研"), "中英文字体分流判断有误")
        }
        // Automatic 0.25em display-layer CJK-Latin kerning (bidirectional, no double spacing, skips CJK punctuation)
        let spaced = StickyFont.nsAttributed("上午9:00 学院**302**会议室（Journal）", size: 12, color: .labelColor)
        try require(StickyFont.serialize(spaced) == "上午9:00 学院**302**会议室（Journal）", "自动留白不得改写原文")
        let expectedKern = Double(StickyFont.cjkLatinKern(for: 12))
        func kernAt(_ attr: NSAttributedString, _ index: Int) -> Double? {
            (attr.attribute(.kern, at: index, effectiveRange: nil) as? NSNumber)?.doubleValue
        }
        try require(abs((kernAt(spaced, 1) ?? 0) - expectedKern) < 0.01, "上午9:00 缺少前侧留白")
        try require(kernAt(spaced, 5) == nil, "9:00 右侧已有空格不应重复加宽")
        try require(abs((kernAt(spaced, 8) ?? 0) - expectedKern) < 0.01, "学院302 缺少前侧留白")
        try require(abs((kernAt(spaced, 11) ?? 0) - expectedKern) < 0.01, "302会议室 缺少后侧留白")
        try require(kernAt(spaced, 15) == nil, "中文左括号紧接英文不应额外加宽")
        let spacedStorage = NSTextStorage(attributedString: StickyFont.nsAttributed("上午9:00", size: 12, color: .labelColor))
        spacedStorage.replaceCharacters(in: NSRange(location: 2, length: 4), with: "")
        StickyFont.normalizeTypography(in: spacedStorage, size: 12, color: .labelColor)
        try require(kernAt(spacedStorage, 1) == nil, "删除数字时残留留白未清除")
        let swiftUIAttr = StickyFont.attributed("上午9:00", size: 12)
        try require(swiftUIAttr.runs.contains { ($0.kern ?? 0) > 2.0 }, "SwiftUI AttributedString 未保留中英留白字距")

        // Verify local-only mode runs cleanly without a remote server
        let localDir = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-local-only-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: localDir) }
        let localModel = AppModel(supportDirectory: localDir, syncMode: .localOnly)
        try require(localModel.projectChoices.count == 1, "纯本地模式未初始化默认项目")
        try require(localModel.addLocalProject(named: "开源模板") == nil, "新增本机项目失败")
        localModel.beginAdding(policy: false)
        localModel.draft.title = "完成本地测试"
        var customBoards = localModel.boardPreferences
        customBoards.research.title = "深度工作"
        customBoards.research.color = .amber
        try require(localModel.saveBoardPreferences(customBoards) == nil, "保存自定义板块设置失败")
        let reloadedLocal = AppModel(supportDirectory: localDir, syncMode: .localOnly)
        try require(reloadedLocal.boardPreferences.title(for: .research) == "深度工作", "重启未恢复自定义板块名称")
        try require(reloadedLocal.boardPreferences.color(for: .research) == .amber, "重启未恢复自定义板块配色")
        try require(reloadedLocal.localProjects.count == 2, "重启未恢复本机项目目录")

        print("富文本字体检查通过：思源宋体搭配 Latin Modern Roman、局部加粗斜体、锁定字号、中英自动留白、纯本地模式")
    }
}
