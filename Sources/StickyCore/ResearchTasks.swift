import Foundation

public struct ResearchChange: Codable, Equatable, Identifiable {
    public var base: DeliveryTask?
    public var task: DeliveryTask
    public var deleting: Bool?
    public var id: String { task.id }
    public init(base: DeliveryTask?, task: DeliveryTask, deleting: Bool? = nil) {
        self.base = base; self.task = task; self.deleting = deleting
    }
}

public enum ResearchMerge: Equatable {
    case write(DeliveryTask)
    case acknowledged(DeliveryTask)
    case delete
    case deletionAcknowledged
    case conflict(String)
}

public enum ResearchTaskMerge {
    private static func sameCompletion(_ a: DeliveryTask, _ b: DeliveryTask) -> Bool {
        guard a.completed == b.completed else { return false }
        if !a.completed { return true }
        if a.completedAt == b.completedAt { return true }
        guard let x = a.completedAt.flatMap(DeliveryCalendar.parseCompletion),
              let y = b.completedAt.flatMap(DeliveryCalendar.parseCompletion) else { return false }
        return x == y
    }
    public static func sameContent(_ a: DeliveryTask, _ b: DeliveryTask) -> Bool {
        a.id == b.id && a.title == b.title && a.projectID == b.projectID && a.projectType == b.projectType
            && a.projectName == b.projectName && a.dueDate == b.dueDate && sameCompletion(a, b)
    }
    private static func choose<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T? {
        if local == base { return remote }
        if remote == base || remote == local { return local }
        return nil
    }
    public static func resolve(_ change: ResearchChange, remote: DeliveryTask?) -> ResearchMerge {
        let local = change.task
        if change.deleting == true {
            guard let remote else { return .deletionAcknowledged }
            return sameContent(change.base ?? local, remote) ? .delete : .conflict("工作台中的任务已有更新，请核对并重新确认删除")
        }
        guard let base = change.base else {
            guard let remote else { return .write(local) }
            return sameContent(local, remote) ? .acknowledged(remote) : .conflict("同一编号的任务已在工作台修改")
        }
        guard let remote else { return .conflict("这项任务已从工作台移除，本机记录已保留") }
        guard let title = choose(base.title, local.title, remote.title),
              let project = choose([base.projectID, base.projectType, base.projectName],
                                   [local.projectID, local.projectType, local.projectName],
                                   [remote.projectID, remote.projectType, remote.projectName]),
              let day = choose(base.dueDate, local.dueDate, remote.dueDate) else {
            return .conflict("任务内容在两端同时修改，本机更改已保留")
        }
        var merged = remote
        merged.title = title; merged.projectID = project[0]; merged.projectType = project[1]
        merged.projectName = project[2]; merged.dueDate = day
        if sameCompletion(local, base) { /* Retain the remote completion. */ }
        else if sameCompletion(remote, base) || sameCompletion(remote, local) {
            merged.completed = local.completed; merged.completedAt = local.completedAt
        } else { return .conflict("完成记录在两端同时修改，本机记录已保留") }
        return sameContent(merged, remote) ? .acknowledged(remote) : .write(merged)
    }

    /// Keep edits made during an in-flight request and adopt unrelated server changes.
    public static func rebased(_ local: DeliveryTask, submitted: DeliveryTask, acknowledged: DeliveryTask) -> DeliveryTask {
        var next = local
        if local.title == submitted.title { next.title = acknowledged.title }
        if [local.projectID, local.projectType, local.projectName] == [submitted.projectID, submitted.projectType, submitted.projectName] {
            next.projectID = acknowledged.projectID; next.projectType = acknowledged.projectType; next.projectName = acknowledged.projectName
        }
        if local.dueDate == submitted.dueDate { next.dueDate = acknowledged.dueDate }
        if sameCompletion(local, submitted) { next.completed = acknowledged.completed; next.completedAt = acknowledged.completedAt }
        next.createdAt = acknowledged.createdAt
        return next
    }
}

public struct ResearchState: Codable, Equatable {
    public var version = 1
    public var remote: DeliveryStoreSnapshot
    public var pending: [ResearchChange]
    public init(remote: DeliveryStoreSnapshot = DeliveryStoreSnapshot(revision: 0, tasks: []), pending: [ResearchChange] = []) {
        self.remote = remote; self.pending = pending
    }
    public var visible: DeliveryStoreSnapshot {
        var tasks = remote.tasks
        for change in pending {
            if change.deleting == true {
                if let index = tasks.firstIndex(where: { $0.id == change.id }),
                   ResearchTaskMerge.resolve(change, remote: tasks[index]) == .delete {
                    tasks.remove(at: index)
                }
                continue
            }
            if let index = tasks.firstIndex(where: { $0.id == change.id }) { tasks[index] = change.task }
            else { tasks.append(change.task) }
        }
        return DeliveryStoreSnapshot(revision: remote.revision, tasks: tasks)
    }
    public mutating func saveLocal(_ task: DeliveryTask) {
        if let index = pending.firstIndex(where: { $0.id == task.id }) {
            if pending[index].deleting != true {
                pending[index].task = task
                return
            }
            pending.remove(at: index)
        }
        if let base = remote.tasks.first(where: { $0.id == task.id }) {
            if !ResearchTaskMerge.sameContent(base, task) { pending.append(ResearchChange(base: base, task: task)) }
        } else { pending.append(ResearchChange(base: nil, task: task)) }
    }
    public mutating func removeLocal(_ task: DeliveryTask) {
        let serverTask = remote.tasks.first { $0.id == task.id }
        if let index = pending.firstIndex(where: { $0.id == task.id }) {
            let previous = pending[index]
            let base = previous.deleting == true ? serverTask : previous.base
            pending[index] = ResearchChange(base: base, task: task, deleting: true)
        } else {
            pending.append(ResearchChange(base: serverTask, task: task, deleting: true))
        }
    }
    public mutating func acknowledgeDeletion(_ submitted: ResearchChange, server: DeliveryStoreSnapshot) {
        remote = server
        pending.removeAll { $0 == submitted }
    }
    public mutating func acknowledge(_ submitted: ResearchChange, server: DeliveryStoreSnapshot) {
        remote = server
        guard let index = pending.firstIndex(where: { $0.id == submitted.id }),
              let acknowledged = server.tasks.first(where: { $0.id == submitted.id }) else { return }
        if pending[index].deleting == true {
            if ResearchTaskMerge.sameContent(pending[index].task, acknowledged) {
                pending[index].base = acknowledged
            }
            return
        }
        let rebased = ResearchTaskMerge.rebased(pending[index].task, submitted: submitted.task, acknowledged: acknowledged)
        if ResearchTaskMerge.sameContent(rebased, acknowledged) { pending.remove(at: index) }
        else { pending[index] = ResearchChange(base: acknowledged, task: rebased) }
    }
}

public struct ResearchFileStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func read() throws -> ResearchState {
        let state = try JSONDecoder().decode(ResearchState.self, from: Data(contentsOf: url))
        try validate(state); return state
    }
    public func initialize(fallback: DeliveryStoreSnapshot?, recovery: ResearchState? = nil) throws -> ResearchState {
        if FileManager.default.fileExists(atPath: url.path) { return try read() }
        let state = recovery ?? ResearchState(remote: fallback ?? DeliveryStoreSnapshot(revision: 0, tasks: []))
        try write(state); return state
    }
    @discardableResult public func update(_ change: (inout ResearchState) throws -> Void) throws -> ResearchState {
        var state = try read(); try change(&state); try write(state); return state
    }
    private func write(_ state: ResearchState) throws {
        try validate(state)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func validate(_ state: ResearchState) throws {
        guard state.version == 1, Set(state.pending.map(\.id)).count == state.pending.count,
              state.pending.allSatisfy({ $0.base == nil || $0.base!.id == $0.id }) else {
            throw WorkbenchFailure.message("本机科研待办格式有误，原文件已保留")
        }
        try validateSnapshot(state.remote)
        try validateSnapshot(state.visible)
        try validateSnapshot(DeliveryStoreSnapshot(revision: 0, tasks: state.pending.map(\.task)))
        for base in state.pending.compactMap(\.base) {
            try validateSnapshot(DeliveryStoreSnapshot(revision: 0, tasks: [base]))
        }
    }
    private func validateSnapshot(_ snapshot: DeliveryStoreSnapshot) throws {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as! [String: Any]
        object["ok"] = true
        _ = try DeliveryStoreSnapshot.decode(JSONSerialization.data(withJSONObject: object))
    }
}
