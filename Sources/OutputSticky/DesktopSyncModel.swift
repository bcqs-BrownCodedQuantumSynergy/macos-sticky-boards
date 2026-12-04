import Foundation
import StickyCore

struct DesktopJournal: Codable {
    var baseline: DesktopData?
    var applying: DesktopData?
    var researchOrder: [String]
    var dailyOrder: [String]
    var boards: TaskBoards? = nil
}
struct DesktopConflict {
    var snapshot: DesktopSnapshot
    var merge: DesktopMerge
    var captured: DesktopData
}

extension AppModel {
    var desktopJournalURL: URL { support.appendingPathComponent("desktop-sync.json") }
    func desktopData() throws -> DesktopData {
        guard !todoReadFailed, !desktopJournalFailed else {
            throw TodoFailure.message("本机同步文件读取失败，原记录已保留")
        }
        var state = try loadTodoState()
        state.items.sort { $0.id < $1.id }
        return DesktopData(todos: state, researchOrder: researchTaskOrder, dailyOrder: dailyTodoOrder, boards: taskBoards)
    }
    func persistDesktopJournal(applying: DesktopData? = nil) throws {
        let value = DesktopJournal(baseline: desktopBaseline, applying: applying,
                                   researchOrder: researchTaskOrder, dailyOrder: dailyTodoOrder, boards: taskBoards)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let bytes = try encoder.encode(value)
        try bytes.write(to: desktopJournalURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: desktopJournalURL.path)
    }
    func recoverDesktopSync() {
        guard FileManager.default.fileExists(atPath: desktopJournalURL.path) else { return }
        do {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let journal = try decoder.decode(DesktopJournal.self, from: Data(contentsOf: desktopJournalURL))
            try journal.baseline?.validate(); try journal.applying?.validate()
            try DesktopData.validateOrder(journal.researchOrder); try DesktopData.validateOrder(journal.dailyOrder)
            desktopBaseline = journal.baseline
            researchTaskOrder = journal.researchOrder; dailyTodoOrder = journal.dailyOrder
            taskBoards = journal.boards ?? TaskBoards()
            taskBoards.policyCatalogVersion = 1
            try taskBoards.validate()
            if let applying = journal.applying { try applyDesktop(applying, baseline: journal.baseline) }
        } catch {
            desktopJournalFailed = true; desktopSyncError = "多台 Mac 同步文件读取失败，原文件已保留"
        }
    }
    func applyDesktop(_ data: DesktopData, baseline: DesktopData?) throws {
        // Durable intent makes an interruption between the journal and todo file recoverable.
        try data.validate(); try baseline?.validate()
        let previous = desktopBaseline
        desktopBaseline = baseline
        do { try persistDesktopJournal(applying: data) }
        catch { desktopBaseline = previous; throw error }
        try todoStore.replace(data.todos)
        todos = data.todos.items; todoCategoryCatalog = data.todos.categories
        researchTaskOrder = data.researchOrder; dailyTodoOrder = data.dailyOrder
        taskBoards = data.boards ?? TaskBoards()
        taskBoards.policyCatalogVersion = 1
        if !AppConfiguration.isFixture {
            UserDefaults.standard.set(researchTaskOrder, forKey: "researchTaskOrder")
            UserDefaults.standard.set(dailyTodoOrder, forKey: "dailyTodoOrder")
        }
        try persistDesktopJournal()
        persistLocalCache()
    }
    func noteDesktopChange() {
        desktopGeneration += 1
        desktopConflict = nil; desktopConflictMessages = []
        desktopLastSync = nil
        guard !desktopJournalFailed else { return }
        do { try persistDesktopJournal() }
        catch { desktopSyncError = "保存多机同步基线失败：\(error.localizedDescription)"; desktopJournalFailed = true }
        requestCalendarSynchronization()
    }
    func synchronizeDesktop() async {
        guard syncMode == .remoteHTTP, !desktopSyncing, !editingTodo, !editingTask, !managingTodoCategories,
              !todoReadFailed, !desktopJournalFailed else { return }
        desktopSyncing = true
        defer { desktopSyncing = false }
        do {
            let initial = try desktopData()
            let generation = desktopGeneration
            let remote = try await client.desktopState()
            // A form or a local mutation during I/O is handled by the next pass.
            guard generation == desktopGeneration, !editingTodo, !editingTask, !managingTodoCategories else { return }
            let merged: DesktopMerge
            if let data = remote.data { merged = DesktopSync.merge(base: desktopBaseline, local: initial, remote: data) }
            else { merged = DesktopMerge(local: initial, remote: initial, conflicts: []) }
            if !merged.conflicts.isEmpty {
                desktopConflict = DesktopConflict(snapshot: remote, merge: merged, captured: initial)
                desktopConflictMessages = merged.conflicts
                desktopSyncError = "多台 Mac 的更改需核对，请在便签设置中打开“多机同步”"
                return
            }
            let saved = remote.data == merged.local ? remote : try await client.saveDesktopState(merged.local, revision: remote.revision)
            guard saved.data == merged.local else { throw TodoFailure.message("云端回读内容不一致，本机记录已保留") }
            guard !editingTodo, !editingTask, !managingTodoCategories else { desktopLastSync = nil; return }
            // Preserve local clicks that happened while the upload was in flight.
            let current = try desktopData()
            let final = DesktopSync.merge(base: initial, local: current, remote: merged.local)
            guard final.conflicts.isEmpty else {
                desktopConflict = DesktopConflict(snapshot: saved, merge: final, captured: current)
                desktopConflictMessages = final.conflicts
                desktopSyncError = "同步期间本机已有更改，请核对多机同步"
                return
            }
            try applyDesktop(final.local, baseline: saved.data)
            desktopConflict = nil; desktopConflictMessages = []; desktopSyncError = ""
            desktopLastSync = final.local == saved.data ? Date() : nil
        } catch {
            desktopSyncError = "多机同步失败：\(error.localizedDescription)；本机待办已保留"
        }
    }
    func resolveDesktopConflict(useLocal: Bool) async {
        guard let conflict = desktopConflict, !desktopSyncing else { return }
        do {
            let current = try desktopData()
            let latest = try await client.desktopState()
            guard !editingTodo, !editingTask, !managingTodoCategories,
                  current == conflict.captured, try desktopData() == conflict.captured, latest == conflict.snapshot else {
                desktopConflict = nil; desktopConflictMessages = []
                await synchronizeDesktop(); return
            }
            let desired = useLocal ? conflict.merge.local : conflict.merge.remote
            // Baseline is only advanced to the read server version; local choice remains pending until saved.
            try applyDesktop(desired, baseline: latest.data)
            desktopGeneration += 1
            desktopConflict = nil; desktopConflictMessages = []
            await synchronizeDesktop()
        } catch { desktopSyncError = "处理同步冲突失败：\(error.localizedDescription)" }
    }
}
