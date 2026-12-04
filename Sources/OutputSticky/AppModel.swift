import AppKit
import Combine
import StickyCore

struct StickyCache: Codable {
    var snapshot: WorkbenchSnapshot?
    var deliveries: DeliveryStoreSnapshot?
    var fetchedAt: Date?
    var research: ResearchState? = nil
    var todos: TodoState? = nil
}

struct DeliveryDraft {
    var id = ""
    var title = ""
    var projectKey = ""
    var dueDate = WorkbenchDate.key()
}

struct ProjectChoice: Identifiable, Equatable {
    var id: String { type + "/" + recordID }
    let name: String
    let type: String
    let recordID: String
}

@MainActor final class AppModel: ObservableObject {
    @Published var snapshot: WorkbenchSnapshot?
    @Published var deliveryStore: DeliveryStoreSnapshot?
    @Published var storeFetchedAt: Date?
    @Published var connected = false
    @Published var refreshing = false
    @Published var loadingProjectChoices = false
    @Published var saving = false
    @Published var sourceError = ""
    @Published var storeError = ""
    @Published var actionError = ""
    @Published var researchReadFailed = false
    @Published private(set) var researchState: ResearchState?
    @Published var networkOnline: Bool?
    @Published private(set) var syncConflicts: [String] = []
    @Published var toast = ""
    @Published var editingTask = false
    @Published var editingNewTask = false
    @Published var draft = DeliveryDraft()
    @Published var editingPolicy = false
    @Published var taskBoards = TaskBoards()
    @Published var boardPreferences: BoardPreferences
    @Published var showingBoardSettings = false
    @Published var localProjects: [LocalProjectItem] = []
    @Published var managingLocalProjects = false
    @Published var llmSettings: LLMSettings
    @Published var showingLLMInbox = false
    @Published var now = Date()
    @Published var calendarWeeks = DeliveryCalendar.weeks()
    @Published var todos: [TodoItem] = []
    @Published var todoCategoryCatalog = TodoCategoryRules.defaults
    @Published var managingTodoCategories = false
    @Published var todoError = ""
    @Published var todoToast = ""
    @Published var todoReadFailed = false
    @Published var editingTodo = false
    @Published var editingNewTodo = false
    @Published var todoDraft = TodoDraft()
    @Published var lastDeletedTodo: TodoItem?
    @Published var researchTaskOrder = AppConfiguration.isFixture ? [] : UserDefaults.standard.stringArray(forKey: "researchTaskOrder") ?? []
    @Published var dailyTodoOrder = AppConfiguration.isFixture ? [] : UserDefaults.standard.stringArray(forKey: "dailyTodoOrder") ?? []
    @Published var alwaysOnTop = UserDefaults.standard.object(forKey: "alwaysOnTop") as? Bool ?? true
    @Published var onAllSpaces = UserDefaults.standard.object(forKey: "onAllSpaces") as? Bool ?? true
    @Published var launchAtLogin = false
    @Published var desktopSyncError = ""
    @Published var desktopLastSync: Date?
    @Published var desktopConflictMessages: [String] = []
    @Published var showingDesktopSync = false
    var desktopBaseline: DesktopData?
    var desktopJournalFailed = false
    var desktopConflict: DesktopConflict?
    var desktopSyncing = false
    var desktopGeneration = 0
    let syncMode: SyncMode
    let connection: WorkbenchConnection
    let calendarSync: CalendarSyncCoordinator
    var onWindowSettingsChanged: (() -> Void)?
    let client: WorkbenchClient
    private var cachedTodoState: TodoState?
    private let network = NetworkAvailability()
    private var workbenchReachable = false
    private var refreshTimer: Timer?
    private var dayClock: DayChangeClock?
    private var calendarSyncRequest: Task<Void, Never>?
    private var editBaseline: DeliveryTask?
    let support: URL
    private var cacheURL: URL { support.appendingPathComponent("workbench-cache.json") }
    var todoStore: TodoFileStore { TodoFileStore(url: support.appendingPathComponent("todos.json")) }
    var researchStore: ResearchFileStore { ResearchFileStore(url: support.appendingPathComponent("research-tasks.json")) }
    var boardPreferencesStore: BoardPreferencesStore { BoardPreferencesStore(url: support.appendingPathComponent("boards-config.json")) }
    var localProjectsStore: LocalProjectsStore { LocalProjectsStore(url: support.appendingPathComponent("local-projects.json")) }
    var llmSettingsStore: LLMSettingsStore { LLMSettingsStore(url: support.appendingPathComponent("llm-config.json")) }

    var currentSynchronizationTasks: [CalendarSyncTask] { CalendarSyncTask.localTasks(research: tasks, daily: todos) }
    var internetSyncSucceeded: Bool {
        if syncMode == .localOnly {
            guard !researchReadFailed, !todoReadFailed else { return false }
            if calendarSync.settings.enabled {
                return calendarSync.connected && !calendarSync.isSyncing && calendarSync.error.isEmpty
            }
            return true
        }
        guard networkOnline == true, connected, !refreshing, !saving,
              !researchReadFailed, !todoReadFailed, sourceError.isEmpty, storeError.isEmpty,
              desktopSyncError.isEmpty, desktopLastSync != nil, !desktopSyncing,
              desktopBaseline == DesktopData(todos: TodoState(items: todos.sorted { $0.id < $1.id }, categories: todoCategoryCatalog), researchOrder: researchTaskOrder, dailyOrder: dailyTodoOrder, boards: taskBoards),
              syncConflicts.isEmpty, researchState?.pending.isEmpty == true else { return false }
        if calendarSync.settings.enabled {
            guard calendarSync.connected, !calendarSync.isSyncing, calendarSync.error.isEmpty,
                  let synchronized = calendarSync.lastSynchronizedLocalTasks else { return false }
            return currentSynchronizationTasks == synchronized.sorted { $0.key < $1.key }
        }
        return true
    }
    var internetSyncDescription: String {
        if syncMode == .localOnly {
            return calendarSync.settings.enabled ? calendarSync.statusText : "纯本地模式"
        }
        if internetSyncSucceeded { return "互联网同步成功" }
        if networkOnline == false { return "互联网同步未完成：等待联网" }
        if refreshing || calendarSync.isSyncing { return "互联网同步未完成：正在同步" }
        return "互联网同步未完成"
    }
    var internetSyncDetail: String {
        var lines = [internetSyncDescription, syncDetail, "日历：" + calendarSync.statusText]
        if !calendarSync.error.isEmpty { lines.append(calendarSync.error) }
        return lines.joined(separator: "\n")
    }

    var syncSummary: String {
        if researchReadFailed { return "本机待办文件读取失败" }
        if syncMode == .localOnly {
            return calendarSync.settings.enabled ? "本机模式 · \(calendarSync.statusText)" : "本机模式 · 自动保存"
        }
        if networkOnline == false { return "未连接互联网，同步失败" }
        if !syncConflicts.isEmpty { return "已保存到本机 · \(syncConflicts.count)项同步需核对" }
        if !storeError.isEmpty { return storeError.hasPrefix("工作台暂未连接") ? "工作台暂未连接，同步失败" : "科研同步失败" }
        if !sourceError.isEmpty { return "项目目录同步失败" }
        let count = researchState?.pending.count ?? 0
        if count > 0 { return "已保存到本机 · \(count)项待同步" }
        if connected, let date = storeFetchedAt { return "已同步工作台 " + WorkbenchDate.display(date) }
        return "本机保存 · 等待同步"
    }
    var syncDetail: String {
        if syncMode == .localOnly {
            var lines = ["当前运行在纯本地模式，所有待办自动保存在本机目录。"]
            lines.append("日历状态：" + calendarSync.statusText)
            if !calendarSync.error.isEmpty { lines.append(calendarSync.error) }
            return lines.joined(separator: "\n")
        }
        var lines = ["待办保存在本机，网络用于同步。"]
        if networkOnline == false { lines.append("未连接互联网，同步失败；联网时自动重试。") }
        for message in [storeError, sourceError, desktopSyncError] where !message.isEmpty && !lines.contains(message) { lines.append(message) }
        lines += syncConflicts
        if let date = storeFetchedAt { lines.append("最近同步：" + WorkbenchDate.display(date)) }
        if let count = researchState?.pending.count, count > 0 { lines.append("\(count)项本机更改待同步；两端冲突时保留本机记录。") }
        return lines.joined(separator: "\n")
    }

    var tasks: [DeliveryTask] { TaskOrder.scheduled(TaskOrder.arrange(deliveryStore?.sortedTasks ?? [], using: researchTaskOrder), completed: { $0.completed }, deadline: { $0.dueDate }, completionDay: { $0.completionDay ?? "" }) }
    func orderedTodos(_ items: [TodoItem]) -> [TodoItem] { TaskOrder.scheduled(TaskOrder.arrange(TodoList.items(items), using: dailyTodoOrder), completed: { $0.completed }, deadline: { $0.scheduledDate }, completionDay: { $0.completedAt.map { WorkbenchDate.key($0) } ?? "" }) }
    func moveResearchTask(_ source: String, to target: String) {
        guard !saving, !researchReadFailed,
              let a = tasks.first(where: { $0.id == source }), let b = tasks.first(where: { $0.id == target }),
              a.completed == b.completed,
              (a.completed ? a.completionDay == b.completionDay : a.dueDate == b.dueDate) else { return }
        researchTaskOrder = TaskOrder.moving(source, to: target, in: tasks.map(\.id))
        if !AppConfiguration.isFixture { UserDefaults.standard.set(researchTaskOrder, forKey: "researchTaskOrder") }
        noteDesktopChange()
    }
    func moveTodo(_ source: String, to target: String) {
        guard !todoReadFailed,
              let a = todos.first(where: { $0.id == source }), let b = todos.first(where: { $0.id == target }),
              a.completed == b.completed,
              (a.completed ? a.completedAt.map { WorkbenchDate.key($0) } == b.completedAt.map { WorkbenchDate.key($0) } : a.scheduledDate == b.scheduledDate) else { return }
        let base = TodoList.items(todos, on: "", scope: .all)
        dailyTodoOrder = TaskOrder.moving(source, to: target, in: orderedTodos(base).map(\.id))
        if !AppConfiguration.isFixture { UserDefaults.standard.set(dailyTodoOrder, forKey: "dailyTodoOrder") }
        noteDesktopChange()
    }
    var workCompletionCounts: [String: WorkDayCounts] { WorkCalendar.counts(research: tasks, daily: todos, boards: taskBoards) }
    var projectChoices: [ProjectChoice] {
        if syncMode == .localOnly {
            var choices = localProjects.map { ProjectChoice(name: $0.name, type: "projects", recordID: $0.id) }
            if let existing = editBaseline, !choices.contains(where: { $0.id == existing.projectKey }) {
                choices.append(ProjectChoice(name: existing.projectName, type: existing.projectType, recordID: existing.projectID))
            }
            return choices
        }
        var choices = (snapshot?.projects ?? []).filter { !$0.isFinished }
            .map { ProjectChoice(name: $0.title, type: "projects", recordID: $0.id) }
        choices += (snapshot?.papers ?? []).filter { !$0.isFinished }
            .map { ProjectChoice(name: $0.title, type: "papers", recordID: $0.id) }
        choices += (snapshot?.events ?? []).filter {
            !$0.isFinished && !["已截止", "已剔除"].contains($0.status.trimmingCharacters(in: .whitespacesAndNewlines))
        }
            .map { ProjectChoice(name: $0.title, type: "events", recordID: $0.id) }
        choices += (snapshot?.reviews ?? []).filter {
            !$0.isFinished && !["已拒邀", "已取消"].contains($0.status.trimmingCharacters(in: .whitespacesAndNewlines))
        }
            .map { ProjectChoice(name: $0.title, type: "reviews", recordID: $0.id) }
        if let existing = editBaseline, !choices.contains(where: { $0.id == existing.projectKey }) {
            choices.append(ProjectChoice(name: existing.projectName, type: existing.projectType, recordID: existing.projectID))
        }
        return choices
    }
    func projectName(for task: DeliveryTask) -> String {
        if syncMode == .localOnly {
            return localProjects.first(where: { $0.id == task.projectID })?.name ?? task.projectName
        }
        let rows: [ResearchRecord]?
        switch task.projectType {
        case "projects": rows = snapshot?.projects
        case "papers": rows = snapshot?.papers
        case "events": rows = snapshot?.events
        case "reviews": rows = snapshot?.reviews
        default: rows = nil
        }
        return rows?.first(where: { $0.id == task.projectID })?.title ?? task.projectName
    }

    init(client: WorkbenchClient = WorkbenchClient(), supportDirectory: URL? = nil,
         syncMode: SyncMode = AppProfile.current.defaultSyncMode,
         displayClock: @escaping () -> Date = Date.init) {
        self.client = client
        self.syncMode = syncMode
        let resolvedSupport = supportDirectory ?? AppConfiguration.fixtureSupportURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppConfiguration.isFixture ? AppProfile.current.fixtureSupportFolderName : AppProfile.current.supportFolderName, isDirectory: true)
        support = resolvedSupport
        boardPreferences = (try? BoardPreferencesStore(url: resolvedSupport.appendingPathComponent("boards-config.json"))
            .read(defaults: AppProfile.current.defaultBoards)) ?? AppProfile.current.defaultBoards
        localProjects = (try? LocalProjectsStore(url: resolvedSupport.appendingPathComponent("local-projects.json"))
            .read(defaultName: AppProfile.current.defaultLocalProjectName))
            ?? [LocalProjectItem(id: "default-project", name: AppProfile.current.defaultLocalProjectName)]
        llmSettings = (try? LLMSettingsStore(url: resolvedSupport.appendingPathComponent("llm-config.json")).read()) ?? LLMSettings()
        connection = WorkbenchConnection(support: support)
        calendarSync = CalendarSyncCoordinator(support: support, client: syncMode == .remoteHTTP ? client : nil, syncMode: syncMode)
        var cachedResearch: ResearchState?
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            if let bytes = try? Data(contentsOf: cacheURL) {
                let cached = try JSONDecoder().decode(StickyCache.self, from: bytes)
                snapshot = cached.snapshot
                cachedResearch = cached.research
                researchState = cached.research; cachedTodoState = cached.todos
                if let store = cached.deliveries { apply(store, fetchedAt: cached.fetchedAt) }
            }
        } catch { actionError = "读取本机缓存失败：\(error.localizedDescription)" }
        do { applyResearch(try researchStore.initialize(fallback: deliveryStore, recovery: cachedResearch)) }
        catch { researchReadFailed = true; actionError = "读取本机科研待办失败，原文件已保留：\(error.localizedDescription)" }
        reloadTodos()
        recoverDesktopSync()
        if !researchReadFailed { persistCache() }
        launchAtLogin = !AppConfiguration.isFixture && FileManager.default.fileExists(atPath: Self.loginPlist.path)
        calendarSync.onNeedsSync = { [weak self] in self?.requestCalendarSynchronization() }
        calendarSync.updateResearchDate = { [weak self] id, expected, date in
            guard let self else { throw WorkbenchFailure.message("工作便签已退出本次同步") }
            try await self.updateResearchDateFromCalendar(id: id, expected: expected, date: date)
        }
        calendarSync.updateDailyDate = { [weak self] id, expected, date in
            guard let self else { throw TodoFailure.message("工作便签已退出本次同步") }
            try self.updateDailyDateFromCalendar(id: id, expected: expected, date: date)
        }
        now = displayClock()
        calendarWeeks = DeliveryCalendar.weeks(through: now)
        dayClock = DayChangeClock(now: displayClock) { [weak self] current in
            self?.updateDisplayedDay(current)
        }
        dayClock?.start()
    }

    func start() {
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        if !AppConfiguration.isFixture {
            network.onChange = { [weak self] available in
                self?.networkOnline = available
                Task { @MainActor in await self?.refresh() }
            }
            network.start()
        } else { Task { await refresh() } }
    }

    private func updateDisplayedDay(_ current: Date) {
        if WorkbenchDate.key(current) != WorkbenchDate.key(now) {
            now = current
            calendarWeeks = DeliveryCalendar.weeks(through: current)
        }
    }

    func refresh() async {
        dayClock?.update()
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; persistCache() }
        if syncMode == .localOnly {
            connected = true
            sourceError = ""
            storeError = ""
            await synchronizeCalendar()
            return
        }
        if networkOnline == false {
            connected = false; workbenchReachable = false; storeError = "未连接互联网，同步失败"
            desktopLastSync = nil
            await synchronizeCalendar()
            return
        }
        await connection.ensureConnected()
        async let tableResult: Result<WorkbenchSnapshot, Error> = capture { try await self.client.snapshot() }
        async let taskResult: Result<DeliveryStoreSnapshot, Error> = capture { try await self.client.deliveries() }
        workbenchReachable = false
        switch await tableResult {
        case .success(let source): snapshot = source; sourceError = ""; workbenchReachable = true
        case .failure(let error):
            sourceError = friendly(error)
            if !(error is URLError) { workbenchReachable = true }
        }
        switch await taskResult {
        case .success(let store):
            workbenchReachable = true
            do {
                guard !researchReadFailed else { throw WorkbenchFailure.message("本机科研文件读取失败，原记录已保留") }
                applyResearch(try researchStore.update { $0.remote = store })
                try await flushResearchChanges(startingWith: store)
                storeFetchedAt = Date(); storeError = ""
            } catch { storeError = friendly(error) }
        case .failure(let error):
            storeError = friendly(error)
            if !(error is URLError) { workbenchReachable = true }
        }
        await synchronizeDesktop()
        connected = sourceError.isEmpty && storeError.isEmpty && deliveryStore != nil && snapshot != nil
        await synchronizeCalendar()
    }

    private func capture<T>(_ action: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await action()) } catch { return .failure(error) }
    }
    private func friendly(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet:
                return "工作台暂未连接，同步失败；待办已保存在本机"
            case .timedOut: return "工作台读取超时，已保留最近读取内容"
            default: break
            }
        }
        return error.localizedDescription
    }
    private func apply(_ store: DeliveryStoreSnapshot, fetchedAt: Date?) {
        deliveryStore = store
        storeFetchedAt = fetchedAt
    }
    private func applyResearch(_ state: ResearchState) {
        researchState = state; deliveryStore = state.visible; researchReadFailed = false
    }
    private func persistCache() {
        do {
            if !todoReadFailed { cachedTodoState = TodoState(items: todos, categories: todoCategoryCatalog) }
            let cache = StickyCache(snapshot: snapshot, deliveries: deliveryStore, fetchedAt: storeFetchedAt,
                research: researchState, todos: cachedTodoState)
            try JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
        } catch { actionError = "保存本机缓存失败：\(error.localizedDescription)" }
    }
    func persistLocalCache() { persistCache() }
    func loadTodoState() throws -> TodoState {
        if !FileManager.default.fileExists(atPath: todoStore.url.path) {
            if let cachedTodoState { return try todoStore.restoreIfMissing(cachedTodoState) }
            let links = try? CalendarLinkStore.read(at: support.appendingPathComponent("google-calendar-links.json"), expectedAccount: nil)
            if !todos.isEmpty || links?.links.keys.contains(where: { $0.hasPrefix("daily/") }) == true {
                throw TodoFailure.message("本机日常待办文件缺失，原日历事项已保留，请恢复待办文件")
            }
        }
        var state = try todoStore.migrateCategories()
        let original = state
        let now = Date()
        for index in state.items.indices { state.items[index].reconcileSubtaskCompletion(now: now) }
        if state != original { try todoStore.replace(state) }
        cachedTodoState = state; return state
    }

    func beginAddingWithLatestChoices(policy: Bool = false) async {
        guard !saving, !researchReadFailed, !editingTask else { return }
        if policy || syncMode == .localOnly { beginAdding(policy: policy); return }
        guard !loadingProjectChoices else { return }
        loadingProjectChoices = true
        defer { loadingProjectChoices = false }
        let openedFromCache = !projectChoices.isEmpty
        if openedFromCache { beginAdding(policy: policy) }
        let openedDraftID = draft.id
        if networkOnline != false {
            do {
                snapshot = try await client.snapshot()
                sourceError = ""
                persistCache()
            } catch {
                sourceError = "项目目录同步失败：\(error.localizedDescription)"
            }
        }
        if openedFromCache {
            if editingTask, editingNewTask, draft.id == openedDraftID,
               !projectChoices.contains(where: { $0.id == draft.projectKey }) {
                draft.projectKey = ""
            }
        } else if !editingTask {
            beginAdding(policy: policy)
        }
    }

    func beginAdding(policy: Bool = false) {
        guard !researchReadFailed else { return }
        editingPolicy = policy
        editBaseline = nil
        guard policy || !projectChoices.isEmpty else { actionError = "没有可选的项目、研究、会议征稿或审稿，请在工作台更新目录"; return }
        draft = DeliveryDraft(id: UUID().uuidString.lowercased(), projectKey: policy ? "" : projectChoices.first!.id)
        editingNewTask = true; actionError = ""; editingTask = true
    }
    func beginEditing(_ task: DeliveryTask) {
        guard !researchReadFailed else { return }
        editingPolicy = taskBoards.policyResearchIDs.contains(task.id)
        editBaseline = task
        let policyKey = taskBoards.policyResearchProjects?[task.id] ?? ""
        draft = DeliveryDraft(id: task.id, title: task.title, projectKey: editingPolicy ? (taskBoards.policyProjects?[policyKey] != nil ? policyKey : "") : task.projectKey, dueDate: task.dueDate.isEmpty && !editingPolicy ? WorkbenchDate.key(now) : task.dueDate)
        editingNewTask = false; actionError = ""; editingTask = true
    }

    func saveDraft() async {
        guard !(editingNewTask && !editingPolicy && loadingProjectChoices) else { return }
        guard !saving, !researchReadFailed else { return }
        let title = RichTaskText.trimmed(draft.title)
        guard !RichTaskText.plainText(title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { actionError = "请填写任务"; return }
        let due = WorkbenchDate.completeDate(draft.dueDate)
        guard editingPolicy || due != nil else {
            actionError = "请填写完整的计划完成日期"; return
        }
        let dueKey = editingPolicy ? (editBaseline?.dueDate ?? "") : WorkbenchDate.key(due!)
        let project: ProjectChoice
        if editingPolicy {
            if !draft.projectKey.isEmpty && taskBoards.policyProjects?[draft.projectKey] == nil {
                actionError = "政策项目已变化，请重新选择"; return
            }
            project = ProjectChoice(name: taskBoards.policyProjects?[draft.projectKey] ?? "无所属项目", type: "projects",
                                    recordID: draft.projectKey.isEmpty ? "policy-unassigned" : draft.projectKey)
        } else {
            guard let selected = projectChoices.first(where: { $0.id == draft.projectKey }) else {
                actionError = "请选择已同步的所属项目"; return
            }
            project = selected
        }
        saving = true; actionError = ""; toast = ""
        defer { saving = false }
        do {
            let baseline = editBaseline
            let stamp = ISO8601DateFormatter().string(from: Date())
            let state = try researchStore.update { state in
                var task: DeliveryTask
                if editingNewTask {
                    task = DeliveryTask(id: draft.id, title: title, projectID: project.recordID,
                        projectType: project.type, projectName: project.name, dueDate: dueKey,
                        createdAt: stamp, updatedAt: stamp)
                } else {
                    guard var current = state.visible.tasks.first(where: { $0.id == draft.id }), current == baseline else {
                        throw WorkbenchFailure.message("这项任务已有修改，请重新打开核对")
                    }
                    current.title = title
                    if !editingPolicy {
                        current.projectID = project.recordID; current.projectType = project.type; current.projectName = project.name
                    }
                    current.dueDate = dueKey; current.updatedAt = stamp
                    task = current
                }
                state.saveLocal(task)
            }
            applyResearch(state); persistCache()
            if editingPolicy {
                if !taskBoards.policyResearchIDs.contains(draft.id) { taskBoards.policyResearchIDs.append(draft.id) }
                var links = taskBoards.policyResearchProjects ?? [:]
                links[draft.id] = draft.projectKey.isEmpty ? nil : draft.projectKey
                taskBoards.policyResearchProjects = links.isEmpty ? nil : links
                noteDesktopChange()
            }
            editingTask = false; toast = "任务已保存到本机"
            requestCalendarSynchronization()
        } catch { actionError = "本机保存失败：\(error.localizedDescription)" }
    }

    func toggleCompletion(_ task: DeliveryTask) async {
        guard !saving, !researchReadFailed else { return }
        saving = true; actionError = ""; toast = ""
        defer { saving = false }
        do {
            let stamp = ISO8601DateFormatter().string(from: Date())
            let state = try researchStore.update { state in
                guard var current = state.visible.tasks.first(where: { $0.id == task.id }), current == task else {
                    throw WorkbenchFailure.message("这项任务已有修改，请核对当前状态")
                }
                let completion = WorkbenchDate.taskCompletionDate(planned: current.dueDate,
                    createdAt: DeliveryCalendar.parseCompletion(current.createdAt), now: Date())
                current.completed.toggle()
                current.completedAt = current.completed ? ISO8601DateFormatter().string(from: completion) : nil
                current.updatedAt = stamp; state.saveLocal(current)
            }
            applyResearch(state); persistCache()
            toast = task.completed ? "已标记为未完成" : "已记录完成，工作日历已更新"
            requestCalendarSynchronization()
        } catch { actionError = "本机保存失败：\(error.localizedDescription)" }
    }

    func deleteResearchTask(_ task: DeliveryTask) {
        guard !saving, !researchReadFailed else { return }
        actionError = ""; toast = ""
        do {
            let state = try researchStore.update { state in
                guard state.visible.tasks.first(where: { $0.id == task.id }) == task else {
                    throw WorkbenchFailure.message("这项待办已有修改，请核对当前内容再删除")
                }
                state.removeLocal(task)
            }
            applyResearch(state); persistCache()
            toast = "待办已删除"
            requestCalendarSynchronization()
        } catch { actionError = "删除待办失败：" + error.localizedDescription }
    }

    private func flushResearchChanges(startingWith source: DeliveryStoreSnapshot) async throws {
        var latest = source
        syncConflicts = []
        let ids = try researchStore.read().pending.map(\.id)
        for id in ids {
            guard let change = try researchStore.read().pending.first(where: { $0.id == id }) else { continue }
            switch ResearchTaskMerge.resolve(change, remote: latest.tasks.first(where: { $0.id == id })) {
            case .conflict(let message):
                syncConflicts.append("「\(change.task.title)」：\(message)")
            case .acknowledged:
                applyResearch(try researchStore.update { $0.acknowledge(change, server: latest) })
            case .deletionAcknowledged:
                applyResearch(try researchStore.update { $0.acknowledgeDeletion(change, server: latest) })
            case .delete:
                let written = try await client.deleteResearchTask(id, revision: latest.revision)
                guard !written.tasks.contains(where: { $0.id == id }) else {
                    throw WorkbenchFailure.message("工作台未接受删除请求")
                }
                let verified = try await client.deliveries()
                guard !verified.tasks.contains(where: { $0.id == id }) else {
                    throw WorkbenchFailure.message("工作台回读仍有该待办，请刷新核对")
                }
                latest = verified
                applyResearch(try researchStore.update { $0.acknowledgeDeletion(change, server: verified) })
            case .write(let desired):
                let written = try await client.synchronize(desired, revision: latest.revision)
                guard let saved = written.tasks.first(where: { $0.id == id }), ResearchTaskMerge.sameContent(saved, desired) else {
                    throw WorkbenchFailure.message("工作台未接受完整更改，本机记录已保留")
                }
                let verified = try await client.deliveries()
                guard let saved = verified.tasks.first(where: { $0.id == id }), ResearchTaskMerge.sameContent(saved, desired) else {
                    throw WorkbenchFailure.message("工作台回读已有变化，本机记录已保留，请核对两端")
                }
                latest = verified
                applyResearch(try researchStore.update { $0.acknowledge(change, server: verified) })
            }
            persistCache()
        }
    }

    func requestCalendarSynchronization() {
        guard !AppConfiguration.isFixture, calendarSyncRequest == nil else { return }
        calendarSyncRequest = Task { [weak self] in
            guard let self else { return }
            defer { self.calendarSyncRequest = nil }
            await self.refresh()
        }
    }

    func synchronizeCalendar() async {
        guard !AppConfiguration.isFixture, !saving, !editingTask, !editingTodo, !managingTodoCategories,
              !todoReadFailed, !researchReadFailed else { return }
        do {
            reloadTodos()
            guard !todoReadFailed else { return }
            applyResearch(try researchStore.read())
            await calendarSync.synchronize(research: tasks, daily: todos,
                workbenchAvailable: workbenchReachable, networkAvailable: networkOnline != false)
        } catch { actionError = "读取本机待办失败：\(error.localizedDescription)" }
    }

    private func updateResearchDateFromCalendar(id: String, expected: String, date: String) async throws {
        guard !saving, !editingTask, !editingTodo, !managingTodoCategories, !researchReadFailed else {
            throw WorkbenchFailure.message("正在编辑待办，本次日历改期等待下一次同步")
        }
        guard let day = WorkbenchDate.completeDate(date), WorkbenchDate.key(day) == date else {
            throw WorkbenchFailure.message("Google 日历返回的计划日期格式有误")
        }
        let state = try researchStore.update { state in
            guard var current = state.visible.tasks.first(where: { $0.id == id }), current.dueDate == expected else {
                throw WorkbenchFailure.message("本机计划日期已有变化，请核对两端日期")
            }
            current.dueDate = date; current.updatedAt = ISO8601DateFormatter().string(from: Date())
            state.saveLocal(current)
        }
        applyResearch(state); persistCache()
        toast = "计划日期已保存到本机"
    }

    private func updateDailyDateFromCalendar(id: String, expected: String, date: String) throws {
        guard !saving, !editingTask, !editingTodo, !managingTodoCategories else {
            throw TodoFailure.message("正在编辑待办，本次日历改期等待下一次同步")
        }
        guard let day = WorkbenchDate.completeDate(date), WorkbenchDate.key(day) == date else {
            throw TodoFailure.message("Google 日历返回的待办日期格式有误")
        }
        _ = try loadTodoState()
        todos = try todoStore.update { items in
            guard let index = items.firstIndex(where: { $0.id == id }), items[index].scheduledDate == expected else {
                throw TodoFailure.message("日常待办日期已变更，请核对日历和便签中的计划日期")
            }
            items[index].scheduledDate = date
        }
        todoReadFailed = false; todoError = ""
        todoToast = "待办日期已与 Google 日历同步"
        persistLocalCache()
        noteDesktopChange()
    }

    func openWorkbench() { NSWorkspace.shared.open(client.base) }
    func changeWindowSettings() {
        UserDefaults.standard.set(alwaysOnTop, forKey: "alwaysOnTop")
        UserDefaults.standard.set(onAllSpaces, forKey: "onAllSpaces")
        onWindowSettingsChanged?()
    }
    func saveBoardPreferences(_ next: BoardPreferences) -> String? {
        let normalized = next.normalized(fallback: AppProfile.current.defaultBoards)
        do {
            try boardPreferencesStore.save(normalized, defaults: AppProfile.current.defaultBoards)
            boardPreferences = normalized
            return nil
        } catch {
            return "保存板块设置失败：\(error.localizedDescription)"
        }
    }

    func addLocalProject(named raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请填写 1 至 60 字的项目名称" }
        guard !localProjects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            return "该项目名称已存在"
        }
        var updated = localProjects
        updated.append(LocalProjectItem(id: UUID().uuidString.lowercased(), name: name))
        do {
            try localProjectsStore.save(updated)
            localProjects = updated
            return nil
        } catch {
            return "保存项目失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func appendLocalProjectsIfMissing(_ names: [String]) -> Int {
        var updated = localProjects
        var added = 0
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 60 else { continue }
            guard !updated.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            updated.append(LocalProjectItem(id: UUID().uuidString.lowercased(), name: name))
            added += 1
        }
        guard added > 0 else { return 0 }
        if (try? localProjectsStore.save(updated)) != nil {
            localProjects = updated
            return added
        }
        return 0
    }

    func deleteLocalProject(id: String) -> String? {
        guard localProjects.count > 1 else { return "至少保留一个项目" }
        let updated = localProjects.filter { $0.id != id }
        do {
            try localProjectsStore.save(updated)
            localProjects = updated
            if draft.projectKey == "projects/\(id)" {
                draft.projectKey = projectChoices.first?.id ?? ""
            }
            return nil
        } catch {
            return "删除项目失败：\(error.localizedDescription)"
        }
    }

    func saveLLMSettings(_ next: LLMSettings, apiKey: String) -> String? {
        do {
            _ = try next.validatedEndpoint()
            _ = try next.validatedModel()
            try llmSettingsStore.save(next)
            if next.provider.requiresAPIKey || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try LLMKeychain.saveKey(apiKey, for: next.provider)
            }
            llmSettings = next
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func buildLLMExtractionContext(for rawText: String) -> LLMExtractionContext {
        var projects = projectChoices.map(\.name)
        for name in (taskBoards.policyProjects ?? [:]).values where !projects.contains(name) {
            projects.append(name)
        }
        return LLMExtractionContext(
            rawText: rawText,
            referenceDate: WorkbenchDate.key(now),
            referenceWeekday: WorkbenchDate.display(now, format: "EEEE"),
            boards: boardPreferences,
            existingProjects: projects,
            existingCategories: todoCategoryCatalog.map(\.name)
        )
    }

    @discardableResult
    func commitExtractedItems(_ items: [LLMExtractedItem], createPrepTodosForResearch: Bool = true) throws -> Int {
        let chosen = items.filter { $0.selected && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !chosen.isEmpty else { return 0 }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let defaultCategory = todoCategoryCatalog.first?.name ?? TodoCategoryRules.defaults.first?.name ?? "Other"
        var committed = 0

        func matchedCategory(for topic: String) -> String {
            let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return defaultCategory }
            if let exact = todoCategoryCatalog.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                return exact.name
            }
            if let partial = todoCategoryCatalog.first(where: {
                $0.name.localizedCaseInsensitiveContains(trimmed) || trimmed.localizedCaseInsensitiveContains($0.name)
            }) {
                return partial.name
            }
            return defaultCategory
        }

        func ensurePolicyProjectID(for topic: String) -> String? {
            let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 100 else { return nil }
            let catalog = taskBoards.policyProjects ?? [:]
            if let existing = catalog.first(where: { $0.value.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                return existing.key
            }
            var updated = catalog
            let newID = UUID().uuidString.lowercased()
            updated[newID] = trimmed
            taskBoards.policyProjects = updated
            return newID
        }

        for item in chosen {
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let day = WorkbenchDate.completeDate(item.date).map { WorkbenchDate.key($0) } ?? WorkbenchDate.key(now)
            let checkedPreps = item.prepSteps
                .filter { $0.selected && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { TodoSubtask(title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines)) }

            switch item.board {
            case .daily:
                let category = matchedCategory(for: item.suggestedTopic)
                let newTodo = TodoItem(
                    title: title,
                    category: category,
                    scheduledDate: day,
                    completed: false,
                    subtasks: checkedPreps
                )
                todos = try todoStore.update { $0.append(newTodo) }
                todoReadFailed = false; todoError = ""
                noteDesktopChange()
                committed += 1

            case .policy:
                if !checkedPreps.isEmpty {
                    let newTodo = TodoItem(
                        title: title,
                        category: matchedCategory(for: item.suggestedTopic),
                        scheduledDate: day,
                        completed: false,
                        subtasks: checkedPreps
                    )
                    todos = try todoStore.update { $0.append(newTodo) }
                    todoReadFailed = false; todoError = ""
                    if !taskBoards.policyDailyIDs.contains(newTodo.id) {
                        taskBoards.policyDailyIDs.append(newTodo.id)
                    }
                    if let projectID = ensurePolicyProjectID(for: item.suggestedTopic) {
                        var links = taskBoards.policyDailyProjects ?? [:]
                        links[newTodo.id] = projectID
                        taskBoards.policyDailyProjects = links
                    }
                    noteDesktopChange()
                } else {
                    let projectID = ensurePolicyProjectID(for: item.suggestedTopic)
                    let taskID = UUID().uuidString.lowercased()
                    let task = DeliveryTask(
                        id: taskID,
                        title: title,
                        projectID: projectID ?? "policy-unassigned",
                        projectType: "projects",
                        projectName: projectID.flatMap { taskBoards.policyProjects?[$0] } ?? "无所属项目",
                        dueDate: day,
                        createdAt: stamp,
                        updatedAt: stamp
                    )
                    let state = try researchStore.update { $0.saveLocal(task) }
                    applyResearch(state)
                    if !taskBoards.policyResearchIDs.contains(taskID) {
                        taskBoards.policyResearchIDs.append(taskID)
                    }
                    if let projectID {
                        var links = taskBoards.policyResearchProjects ?? [:]
                        links[taskID] = projectID
                        taskBoards.policyResearchProjects = links
                    }
                    noteDesktopChange()
                }
                committed += 1

            case .research:
                let topic = item.suggestedTopic.trimmingCharacters(in: .whitespacesAndNewlines)
                var chosenProject = projectChoices.first(where: {
                    !topic.isEmpty && ($0.name.caseInsensitiveCompare(topic) == .orderedSame ||
                                       $0.name.localizedCaseInsensitiveContains(topic))
                })
                if chosenProject == nil && syncMode == .localOnly && !topic.isEmpty {
                    _ = appendLocalProjectsIfMissing([topic])
                    chosenProject = projectChoices.first(where: { $0.name.caseInsensitiveCompare(topic) == .orderedSame })
                }
                let fallbackProject = chosenProject ?? projectChoices.first ?? ProjectChoice(
                    name: AppProfile.current.defaultLocalProjectName,
                    type: "projects",
                    recordID: "default-project"
                )
                let task = DeliveryTask(
                    id: UUID().uuidString.lowercased(),
                    title: title,
                    projectID: fallbackProject.recordID,
                    projectType: fallbackProject.type,
                    projectName: fallbackProject.name,
                    dueDate: day,
                    createdAt: stamp,
                    updatedAt: stamp
                )
                let state = try researchStore.update { $0.saveLocal(task) }
                applyResearch(state)
                if createPrepTodosForResearch && !checkedPreps.isEmpty {
                    let prepTodo = TodoItem(
                        title: "准备：\(title)",
                        category: matchedCategory(for: item.suggestedTopic),
                        scheduledDate: day,
                        completed: false,
                        subtasks: checkedPreps
                    )
                    todos = try todoStore.update { $0.append(prepTodo) }
                    todoReadFailed = false; todoError = ""
                    noteDesktopChange()
                }
                committed += 1
            }
        }
        persistCache()
        toast = "已导入 \(committed) 项智能提取事项"
        requestCalendarSynchronization()
        return committed
    }

    static var loginPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(AppProfile.current.bundleIdentifier).plist")
    }
    func setLogin(_ enabled: Bool) {
        guard !AppConfiguration.isFixture else { return }
        do {
            if enabled {
                guard let executable = Bundle.main.executableURL else { return }
                let data: [String: Any] = ["Label": AppProfile.current.bundleIdentifier,
                    "ProgramArguments": [executable.path], "RunAtLoad": true,
                    "ProcessType": "Interactive", "StandardOutPath": "/tmp/output-sticky.log",
                    "StandardErrorPath": "/tmp/output-sticky.log"]
                let bytes = try PropertyListSerialization.data(fromPropertyList: data, format: .xml, options: 0)
                try FileManager.default.createDirectory(at: Self.loginPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: Self.loginPlist, options: .atomic)
            } else if FileManager.default.fileExists(atPath: Self.loginPlist.path) {
                try FileManager.default.removeItem(at: Self.loginPlist)
            }
            launchAtLogin = enabled
        } catch { actionError = "登录启动设置失败：\(error.localizedDescription)" }
    }
}
